$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
public static class Desk {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct NID { public int cb; public IntPtr hwnd; public int id; public int flags; public int msg; public IntPtr icon;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string tip; public int state; public int mask;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string info; public int version;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string title; public int infoFlags; public Guid guid; public IntPtr balloon; }
  [StructLayout(LayoutKind.Sequential)] public struct IDENT { public int cb; public IntPtr hwnd; public int id; public Guid guid; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int l, t, r, b; }
  [StructLayout(LayoutKind.Sequential)] public struct MSG { public IntPtr hwnd; public uint m; public IntPtr w; public IntPtr l; public uint time; public int x, y; }
  public delegate IntPtr WndProc(IntPtr h, uint m, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct WC { public int cb; public int style; public WndProc proc; public int ce, we; public IntPtr inst, icon, cur, br; public string menu, name; public IntPtr sm; }
  [StructLayout(LayoutKind.Sequential)] public struct MI { public int dx, dy, data, flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Sequential)] public struct KI { public short vk, scan; public int flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Explicit)] public struct INPUT { [FieldOffset(0)] public int type; [FieldOffset(8)] public MI mi; [FieldOffset(8)] public KI ki; }
  [DllImport("shell32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Shell_NotifyIconW(int m, ref NID d);
  [DllImport("shell32")] static extern int Shell_NotifyIconGetRect(ref IDENT i, out RECT r);
  [DllImport("user32", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassExW(ref WC c);
  [DllImport("user32", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(int ex, string c, string t, int s, int x, int y, int w, int h, IntPtr p, IntPtr m, IntPtr i, IntPtr l);
  [DllImport("user32")] static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32")] static extern bool PeekMessageW(out MSG m, IntPtr h, uint a, uint b, uint r);
  [DllImport("user32")] static extern IntPtr DispatchMessageW(ref MSG m);
  [DllImport("user32", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessageW(string s);
  [DllImport("user32", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t);
  [DllImport("user32")] static extern IntPtr LoadIconW(IntPtr i, IntPtr n);
  [DllImport("user32")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32")] static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32", SetLastError = true)] static extern bool RegisterHotKey(IntPtr h, int id, uint mod, uint vk);
  [DllImport("user32", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] i, int cb);
  [DllImport("user32", SetLastError = true)] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32")] static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);
  [DllImport("user32", SetLastError = true)] static extern IntPtr OpenInputDesktop(uint f, bool i, uint a);
  [DllImport("user32", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformationW(IntPtr h, int i, StringBuilder b, int n, out int need);
  [DllImport("user32")] static extern IntPtr GetProcessWindowStation();
  [DllImport("ntdll")] static extern int NtSuspendProcess(IntPtr p);
  [DllImport("ntdll")] static extern int NtResumeProcess(IntPtr p);
  [DllImport("user32")] static extern bool EnumDisplaySettingsW(IntPtr d, int m, IntPtr dm);
  static IntPtr hwnd; static uint created; static int seenCreated, seenCallback, seenHotkey, lastEvent; static WndProc keep;
  static IntPtr Proc(IntPtr h, uint m, IntPtr w, IntPtr l) {
    if (m == created) { seenCreated++; }
    if (m == 0x8001) { seenCallback++; lastEvent = (int)(l.ToInt64() & 0xffff); }
    if (m == 0x0312) { seenHotkey++; }
    return DefWindowProcW(h, m, w, l);
  }
  static void Pump(int ms, Func<bool> done) { var s = Stopwatch.StartNew(); MSG m; while (s.ElapsedMilliseconds < ms) { while (PeekMessageW(out m, IntPtr.Zero, 0, 0, 1)) DispatchMessageW(ref m); if (done != null && done()) return; Thread.Sleep(5); } }
  static NID Data() { var d = new NID(); d.cb = Marshal.SizeOf(typeof(NID)); d.hwnd = hwnd; d.id = 1; d.flags = 1 | 2 | 4 | 0x80; d.msg = 0x8001; d.icon = LoadIconW(IntPtr.Zero, new IntPtr(32512)); d.tip = "scout"; return d; }
  static string Name(IntPtr h) { var b = new StringBuilder(128); int n; GetUserObjectInformationW(h, 2, b, 256, out n); return b.ToString(); }
  static void Say(string s) { Console.WriteLine("[desk] " + s); }
  static void Click(int x, int y) { SetCursorPos(x, y); Pump(150, null); var i = new INPUT[2]; i[0].mi.flags = 2; i[1].mi.flags = 4; uint n = SendInput(2, i, Marshal.SizeOf(typeof(INPUT))); Say("click sent=" + n); }
  static int Promote() { int n = 0; using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Control Panel\NotifyIconSettings", true)) { if (k == null) return -1; foreach (var s in k.GetSubKeyNames()) using (var e = k.OpenSubKey(s, true)) { Say("icon settings " + e.GetValue("ExecutablePath") + " promoted=" + e.GetValue("IsPromoted")); e.SetValue("IsPromoted", 1, Microsoft.Win32.RegistryValueKind.DWord); n++; } } return n; }
  static string Rect() { var i = new IDENT(); i.cb = Marshal.SizeOf(typeof(IDENT)); i.hwnd = hwnd; i.id = 1; RECT r; int hr = Shell_NotifyIconGetRect(ref i, out r); return "hr=0x" + hr.ToString("x") + " " + r.l + "," + r.t + "," + r.r + "," + r.b; }
  public static void Run() {
    SetProcessDpiAwarenessContext(new IntPtr(-4));
    Say("session=" + Process.GetCurrentProcess().SessionId + " station=" + Name(GetProcessWindowStation()) + " input=" + Name(OpenInputDesktop(0, false, 1)));
    foreach (var p in Process.GetProcessesByName("explorer")) Say("explorer pid=" + p.Id + " session=" + p.SessionId + " started=" + Started(p));
    Say("taskbar=" + FindWindowW("Shell_TrayWnd", null));
    if (FindWindowW("Shell_TrayWnd", null) == IntPtr.Zero) {
      var s = Stopwatch.StartNew(); Process.Start("explorer.exe");
      while (FindWindowW("Shell_TrayWnd", null) == IntPtr.Zero && s.ElapsedMilliseconds < 60000) Thread.Sleep(100);
      Say("started explorer, taskbar=" + FindWindowW("Shell_TrayWnd", null) + " after " + s.ElapsedMilliseconds + " ms");
      Thread.Sleep(5000);
    }
    created = RegisterWindowMessageW("TaskbarCreated"); keep = Proc;
    var c = new WC(); c.cb = Marshal.SizeOf(typeof(WC)); c.proc = keep; c.name = "ScoutDesk"; RegisterClassExW(ref c);
    hwnd = CreateWindowExW(0, "ScoutDesk", "scout", 0x00CF0000, 100, 100, 500, 300, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
    Say("window=" + hwnd + " dpi=" + GetDpiForWindow(hwnd));
    var d = Data(); var w = Stopwatch.StartNew(); bool ok = Shell_NotifyIconW(0, ref d); Say("tray add ok=" + ok + " in " + w.ElapsedMilliseconds + " ms err=" + Marshal.GetLastWin32Error());
    d.version = 4; Say("tray version ok=" + Shell_NotifyIconW(4, ref d)); Pump(1500, null);
    Say("tray rect " + Rect());
    Say("promoted " + Promote()); Pump(2500, null); Say("tray rect when promoted " + Rect());
    var id = new IDENT(); id.cb = Marshal.SizeOf(typeof(IDENT)); id.hwnd = hwnd; id.id = 1; RECT r;
    if (Shell_NotifyIconGetRect(ref id, out r) >= 0) { Click((r.l + r.r) / 2, (r.t + r.b) / 2); Pump(2000, () => seenCallback > 2); Say("tray callbacks=" + seenCallback + " last=0x" + lastEvent.ToString("x")); }
    ShowWindow(hwnd, 5); Pump(300, null); bool f = SetForegroundWindow(hwnd); Pump(500, null); Say("foreground call=" + f + " is ours=" + (GetForegroundWindow() == hwnd) + " current=" + GetForegroundWindow());
    Say("hotkey registered=" + RegisterHotKey(hwnd, 7, 0x4000 | 2 | 4, 0x4B));
    var k = new INPUT[6]; short[] vk = { 0x11, 0x10, 0x4B, 0x4B, 0x10, 0x11 }; for (int n = 0; n < 6; n++) { k[n].type = 1; k[n].ki.vk = vk[n]; k[n].ki.flags = n > 2 ? 2 : 0; }
    Say("keys sent=" + SendInput(6, k, Marshal.SizeOf(typeof(INPUT)))); Pump(1500, () => seenHotkey > 0); Say("hotkey seen=" + seenHotkey);
    RECT a; GetWindowRect(hwnd, out a); SetCursorPos(a.l + 150, a.t + 15); Pump(200, null);
    var t = new Thread(() => { var i = new INPUT[1]; i[0].mi.flags = 2; SendInput(1, i, Marshal.SizeOf(typeof(INPUT))); for (int n = 1; n <= 10; n++) { Thread.Sleep(40); SetCursorPos(a.l + 150 + n * 10, a.t + 15 + n * 8); var mv = new INPUT[1]; mv[0].mi.flags = 1; SendInput(1, mv, Marshal.SizeOf(typeof(INPUT))); } Thread.Sleep(80); i[0].mi.flags = 4; SendInput(1, i, Marshal.SizeOf(typeof(INPUT))); });
    t.Start(); Pump(2000, null); t.Join(); RECT b2; GetWindowRect(hwnd, out b2); Say("native caption drag moved by " + (b2.l - a.l) + "," + (b2.t - a.t));
    ShowWindow(hwnd, 0);
    foreach (var p in Process.GetProcessesByName("explorer")) {
      if (p.SessionId != Process.GetCurrentProcess().SessionId) continue;
      NtSuspendProcess(p.Handle); w.Restart(); d = Data(); d.tip = "scout hung"; ok = Shell_NotifyIconW(1, ref d); Say("modify while explorer hangs ok=" + ok + " after " + w.ElapsedMilliseconds + " ms err=" + Marshal.GetLastWin32Error()); NtResumeProcess(p.Handle);
    }
    Pump(1000, null); seenCreated = 0;
    foreach (var p in Process.GetProcessesByName("explorer")) { try { p.Kill(); } catch (Exception e) { Say("kill: " + e.Message); } }
    w.Restart(); Pump(15000, () => seenCreated > 0); Say("TaskbarCreated by itself=" + seenCreated + " after " + w.ElapsedMilliseconds + " ms");
    if (seenCreated == 0) { Process.Start("explorer.exe"); w.Restart(); Pump(30000, () => seenCreated > 0); Say("TaskbarCreated after starting explorer=" + seenCreated + " after " + w.ElapsedMilliseconds + " ms"); }
    Pump(1000, null); d = Data(); ok = Shell_NotifyIconW(1, ref d); Say("modify after restart=" + ok); ok = Shell_NotifyIconW(0, ref d); Say("add after restart=" + ok); Pump(1000, null); Say("rect " + Rect());
    w.Restart(); Say("delete=" + Shell_NotifyIconW(2, ref d) + " in " + w.ElapsedMilliseconds + " ms");
  }
  static string Started(Process p) { try { return p.StartTime.ToString("HH:mm:ss"); } catch { return "?"; } }
}
'@
$os = Get-CimInstance Win32_OperatingSystem
"[desk] $($os.Caption) $($os.Version) boot=$($os.LastBootUpTime) admin=$(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators'))"
function Shot($name) {
  try {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
    $bmp.Save("$PWD\out\$name.png"); "[desk] screenshot $name $($b.Width)x$($b.Height)"
  } catch { "[desk] screenshot failed: $_" }
}
Shot before
try { [Desk]::Run() } catch { "[desk] failed: $_" }
Shot after
