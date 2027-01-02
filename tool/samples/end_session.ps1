# Tells every window of a process that Windows is logging off, which is the one
# goodbye the app cannot take for hiding to the tray.
param([int]$Id)
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class Goodbye {
  delegate bool Each(IntPtr window, IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each each, IntPtr data);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint id);
  [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(
    IntPtr window, uint message, IntPtr w, IntPtr l, uint flags, uint wait, out IntPtr result);

  public static int Say(uint id) {
    var windows = new List<IntPtr>();
    EnumWindows((window, data) => {
      uint owner;
      GetWindowThreadProcessId(window, out owner);
      if (owner == id) windows.Add(window);
      return true;
    }, IntPtr.Zero);
    foreach (var window in windows) {
      IntPtr result;
      SendMessageTimeout(window, 0x0011, IntPtr.Zero, IntPtr.Zero, 2, 5000, out result);
      SendMessageTimeout(window, 0x0016, (IntPtr)1, IntPtr.Zero, 2, 10000, out result);
    }
    return windows.Count;
  }
}
'@
"told $([Goodbye]::Say($Id)) windows"
