Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class F {
  [DllImport("user32")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32", CharSet = CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, StringBuilder b, int n);
  [DllImport("user32", CharSet = CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder b, int n);
  [DllImport("user32")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32")] public static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
  [DllImport("user32")] public static extern IntPtr WindowFromPoint(long p);
  [DllImport("user32")] public static extern IntPtr GetCapture();
  [DllImport("user32")] public static extern int GetSystemMetrics(int i);
  public static string Who(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); var c = new StringBuilder(200); var t = new StringBuilder(200); GetClassNameW(h, c, 200); GetWindowTextW(h, t, 200); string n = "?"; try { n = System.Diagnostics.Process.GetProcessById((int)p).ProcessName; } catch {} return h + " " + n + " [" + c + "] '" + t + "'"; }
}
'@
$form = New-Object System.Windows.Forms.Form
$form.StartPosition = 'Manual'; $form.Location = '300,200'; $form.Size = '400,300'; $form.Text = 'front'
$script:seen = 0
$form.Add_MouseDown({ $script:seen++ })
$form.Show()
function Pump($ms) { $w = [Diagnostics.Stopwatch]::StartNew(); while ($w.ElapsedMilliseconds -lt $ms) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 } }
$clock = [Diagnostics.Stopwatch]::StartNew()
Pump 500
for ($i = 0; $i -lt 12; $i++) {
  $before = [F]::Who([F]::GetForegroundWindow())
  $form.TopMost = $true; $form.TopMost = $false
  [F]::SetCursorPos(500, 350) | Out-Null; [F]::mouse_event(1, 0, 0, 0, [IntPtr]::Zero); Pump 200
  $under = [F]::Who([F]::WindowFromPoint(500 + (350L -shl 32)))
  $script:seen = 0
  [F]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero); Pump 60; [F]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero); Pump 400
  $after = [F]::Who([F]::GetForegroundWindow())
  "[front] $([int]$clock.Elapsed.TotalSeconds) got $($script:seen) front $before | under $under | then $after"
  if ($i -in 0, 3, 20) { $b = New-Object Drawing.Bitmap 1024, 768; $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save("$PWD\out\front-$i.png") }
  # Somebody else comes to the front again, as a console that is opened does.
  Pump 8000
}
