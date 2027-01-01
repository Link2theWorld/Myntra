$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Collections.Generic;
public static class Bar {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int l, t, r, b; }
  [StructLayout(LayoutKind.Sequential)] public struct MI { public int dx, dy, data, flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Explicit)] public struct INPUT { [FieldOffset(0)] public int type; [FieldOffset(8)] public MI mi; }
  public delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder b, int n);
  [DllImport("user32", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string c, string t);
  [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32")] static extern bool IsZoomed(IntPtr h);
  [DllImport("user32")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32")] static extern uint SendInput(uint n, INPUT[] i, int cb);
  [DllImport("user32")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);
  [DllImport("user32")] static extern int SendMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32")] static extern IntPtr WindowFromPoint(long p);
  [DllImport("user32")] static extern int GetSystemMetrics(int i);
  [DllImport("user32")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
  static IntPtr w;
  static void Say(string s) { Console.WriteLine("[bar] " + s); }
  static RECT R() { RECT r; GetWindowRect(w, out r); return r; }
  [DllImport("user32")] static extern bool GetCursorPos(out long p);
  static uint sent;
  static void Move(int x, int y) { SetCursorPos(x, y); var i = new INPUT[1]; i[0].mi.flags = 1; sent += SendInput(1, i, Marshal.SizeOf(typeof(INPUT))); }
  static void Button(int flag) { var i = new INPUT[1]; i[0].mi.flags = flag; sent += SendInput(1, i, Marshal.SizeOf(typeof(INPUT))); }
  static void Click(int x, int y, int down, int up) { Move(x, y); Thread.Sleep(150); Button(down); Thread.Sleep(40); Button(up); Thread.Sleep(40); }
  static int Hit(int x, int y) { return SendMessageW(w, 0x84, IntPtr.Zero, new IntPtr((y << 16) | (x & 0xffff))); }
  static List<string> Tops() { var l = new List<string>(); EnumWindows((h, p) => { if (IsWindowVisible(h)) { var b = new StringBuilder(200); GetClassNameW(h, b, 200); l.Add(b.ToString()); } return true; }, IntPtr.Zero); return l; }
  public static void Run(string shots) {
    SetProcessDpiAwarenessContext(new IntPtr(-4));
    for (int i = 0; i < 100 && (w = FindWindowW(null, "Myntra Stage")) == IntPtr.Zero; i++) Thread.Sleep(100);
    Thread.Sleep(2000);
    SetWindowPos(w, new IntPtr(-1), 0, 0, 0, 0, 3);
    Say("foreground call " + SetForegroundWindow(w) + " ours " + (GetForegroundWindow() == w));
    var a = R(); int mid = a.l + 400, y = a.t + 20, max = a.r - 7 - 69;
    Say("rect " + a.l + "," + a.t + "," + a.r + "," + a.b);
    Say("hit caption " + Hit(mid, y) + " hole " + Hit(a.l + 158, y) + " max " + Hit(max, y) + " top " + Hit(mid, a.t + 2) + " body " + Hit(mid, a.t + 200));
    Move(mid, y); Thread.Sleep(200); long at; GetCursorPos(out at); Say("cursor " + (int)at + "," + (int)(at >> 32) + " wanted " + mid + "," + y + " sent " + sent + " over " + WindowFromPoint(at) + " window " + w); Button(2); Thread.Sleep(100);
    for (int i = 1; i <= 10; i++) { Move(mid + i * 10, y + i * 8); Thread.Sleep(30); }
    Button(4); Thread.Sleep(400);
    var b = R(); Say("drag moved by " + (b.l - a.l) + "," + (b.t - a.t) + " size kept " + ((b.r - b.l) == (a.r - a.l)));
    { var s0 = R(); int sx = s0.l + 420, sy = s0.t + 24; Move(sx, sy); Thread.Sleep(900); Button(2); Thread.Sleep(700);
      for (int i = 1; i <= 20; i++) { Move(sx + i * 5, sy + i * 4); Thread.Sleep(60); } Thread.Sleep(300); Button(4); Thread.Sleep(500);
      b = R(); Say("slow drag moved by " + (b.l - s0.l) + "," + (b.t - s0.t)); }
    Click(b.l + 158, b.t + 20, 2, 4); Thread.Sleep(300); Say("clicked hole");
    Move(b.l + 400, b.t + 20); Thread.Sleep(700); Click(b.l + 400, b.t + 20, 2, 4); Button(2); Thread.Sleep(40); Button(4); Thread.Sleep(600); Say("double click zoomed " + IsZoomed(w));
    var z = R(); Say("zoomed rect " + z.l + "," + z.t + "," + z.r + "," + z.b);
    Move(z.l + 408, 15); Thread.Sleep(700); Click(z.l + 408, 15, 2, 4); Button(2); Thread.Sleep(40); Button(4); Thread.Sleep(600); Say("double click again zoomed " + IsZoomed(w));
    b = R(); max = b.r - 7 - 69; var before = Tops();
    Move(max - 60, b.t + 20); Thread.Sleep(200); Move(max, b.t + 20); Thread.Sleep(100); Move(max + 2, b.t + 21); Thread.Sleep(1500);
    var after = Tops(); foreach (var c in before) after.Remove(c); Say("hover over maximize shows [" + string.Join(" ", after) + "]");
    Shot(shots + "\\hover.png");
    Click(max, b.t + 20, 2, 4); Thread.Sleep(600); Say("click on maximize zoomed " + IsZoomed(w));
    z = R(); Click(z.r - 8 - 69, 15, 2, 4); Thread.Sleep(600); Say("click on maximize again zoomed " + IsZoomed(w));
    b = R(); Click(b.l + 400, b.t + 20, 8, 16); Thread.Sleep(500); Say("right click menu " + Tops().Contains("#32768")); Shot(shots + "\\menu.png");
    SendMessageW(w, 0x1f, IntPtr.Zero, IntPtr.Zero);
  }
  public static void Shot(string f) { int x = GetSystemMetrics(0), y = GetSystemMetrics(1); using (var m = new System.Drawing.Bitmap(x, y)) { using (var g = System.Drawing.Graphics.FromImage(m)) g.CopyFromScreen(0, 0, 0, 0, m.Size); m.Save(f); } }
}
'@ -ReferencedAssemblies System.Drawing, System.Drawing.Common, System.Drawing.Primitives, System.Collections, System.Console, System.Threading.Thread, System.Diagnostics.Process, System.Runtime.InteropServices, System.Private.Windows.Core, System.Private.Windows.GdiPlus, System.ComponentModel.Primitives
if ($env:SKIP_SETUP_PAGE) {
  reg.exe add 'HKLM\SOFTWARE\Policies\Microsoft\Windows\OOBE' /v DisablePrivacyExperience /t REG_DWORD /d 1 /f
  Get-Process | Where-Object { $_.ProcessName -match 'WWAHost|CloudExperience|OOBE|msoobe|FirstLogonAnim' } | ForEach-Object { "[bar] setup page $($_.ProcessName)"; Stop-Process $_ -Force }
  Start-Sleep 5
  Get-Process | Where-Object { $_.MainWindowTitle -or $_.ProcessName -eq 'explorer' } | ForEach-Object { "[bar] running $($_.ProcessName) $($_.MainWindowTitle)" }
}
$info = [System.Diagnostics.ProcessStartInfo]::new($env:STAGE_APP)
$info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.UseShellExecute = $false
$app = [System.Diagnostics.Process]::Start($info)
$read = $app.StandardOutput.ReadToEndAsync()
[Bar]::Run((Resolve-Path out).Path)
$app.StandardInput.WriteLine('quit')
if (-not $app.WaitForExit(5000)) { $app.Kill() }
$read.Result
