# Kill Switch, LAN Allowlist and Recovery

While Myntra is connected, the system firewall blocks traffic that does not go through the tunnel. If the core crashes, the computer stays offline. If it is still offline after Myntra was removed, go to [section 3](#3-recovering-internet-access-after-removing-myntra).

Web version: <https://link2theworld.github.io/Myntra/kill-switch/>

---

## 1. How the Firewall Kill Switch Works Across Operating Systems

| OS | Firewall Engine | Scope & Persistence |
|---|---|---|
| **Windows 10/11** | Windows Filtering Platform (**WFP**) via privileged `MyntraConcordHelper` | Holds from boot until Myntra takes over; survives core crashes; covers WSL 2 via VirtioProxy policy + Hyper-V firewall guard |
| **macOS 12+** | **pf** (Packet Filter) | Holds from boot and survives core crashes; requires admin account and running from `/Applications` (not directly from the `.dmg`). Since 4.1.1, only Myntra's own core gets past the block. Intel Macs stay on 3.5.0, which still lets every `root` program past |
| **Linux (Concord 3.5.0)** | **nftables** (`inet myntra_killswitch` table) + `systemd` bootguard | Covers host traffic plus forwarded container and VM traffic on the host; briefly cleared if `firewall-cmd --reload` / `nft flush ruleset` runs until Helper re-applies |
| **Android 7.0+** | OS VPN Settings (no app firewall) | Enable **Always-on VPN** and **Block connections without VPN** (Android 8.0+) under Settings → General → Kill switch |
| **iOS 15+** | None | iOS provides no firewall API to apps; no kill switch and no Strict Mode |

### Standard Kill Switch vs Strict Mode (Desktop)

- **Normal mode:** Disconnecting or quitting lifts the block until the next restart (with a red warning on the home page and tray icon). Pausing protection lifts the block explicitly after an administrator prompt.
- **Strict Mode:** Keeps the firewall block active whenever Myntra is not connected—blocking even Myntra's own subscription updates and speed tests until connected. Allowing direct internet access or turning Strict Mode off requires an administrator prompt. Turning Strict Mode on locks the LAN allowlist to its current networks.

---

## 2. Local Network (LAN) Isolation & Allowlist

By default, Myntra blocks all LAN traffic—including your router admin page, NAS, network printers, and screen casting—to stop local discovery or UPnP/NAT-PMP from revealing your public IP.

To allow specific local devices, add them under **Settings › General → LAN allowlist**:
- Add specific device IPs/CIDRs (avoid allowlisting your router unless necessary, since UPnP/NAT-PMP can expose your public IP to local apps).
- **Screen casting, AirPlay & mDNS/SSDP discovery:** add `224.0.0.251` and `239.255.255.250`.
- **AirDrop (macOS):** add `fe80::/10`.
- **File sharing and remote login into a Mac (4.1.1 and later):** add the devices that connect to it.

---

## 3. Recovering Internet Access After Removing Myntra

If desktop Myntra is still installed, simply turn **Strict Mode off** in Settings before uninstalling.

If you already removed Myntra with Strict Mode on, deleted the Windows portable zip, or manually deleted files on Linux, the OS firewall block stays active. Restore connectivity using the matching platform procedure. If Myntra is still running, quit it first, or it may put the block back.

### Windows

1. Right-click **Start**, choose the entry marked *Admin* (**Terminal**, **Windows PowerShell** and **Command Prompt** all work), and paste this line. It needs no network: it uses the service Myntra left, removes it, lifts the block, turns Strict Mode off and gives WSL back its network settings. Nothing is printed when it is done.
   ```powershell
   powershell -NoProfile -Command "Set-Variable ErrorActionPreference Stop; cd -LiteralPath (Split-Path ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\MyntraConcordHelper').ImagePath -replace '^\W|\W? --owner-sid.*')); .\MyntraConcordHelper uninstall; .\MyntraConcordHelper --release-kill-switch"
   ```
2. If it prints `os error 5`, the window is not an administrator one: open the entry marked *Admin* and paste the line again.
3. If it prints an error in red and the computer is still offline, that service or its program is gone. Download **`MyntraRepair-windows-amd64.exe`** ([amd64](https://github.com/Link2theWorld/Myntra/releases/download/v2.4.0/MyntraRepair-windows-amd64.exe) / [arm64](https://github.com/Link2theWorld/Myntra/releases/download/v2.4.0/MyntraRepair-windows-arm64.exe)) on another device, transfer it over, and run as Administrator (SmartScreen: *More info → Run anyway*).

### macOS

1. On an administrator account, open Terminal, paste this line and enter your login password. It needs no network: it lifts the block, turns Strict Mode off, and removes the service and the copy of the core that run as root. Nothing is printed after the password when it is done. Run it as well when you delete the app yourself, offline or not.
   ```bash
   h='/Library/Application Support/Myntra Concord/MyntraConcordHelper'; sudo "$h" --release-kill-switch && sudo "$h" uninstall
   ```
2. If it prints `command not found` and the computer is still offline, that service is gone. Download and unzip [`MyntraRepair-macos.zip`](https://github.com/Link2theWorld/Myntra/releases/download/v2.4.0/MyntraRepair-macos.zip) on another device, transfer it over and double-click `MyntraRepair.command` (or run `sudo sh <path-to-MyntraRepair.command>` in Terminal).

### Web pages still do not open on Windows or macOS

If the block is gone but a browser still fails, the system proxy is probably still on, pointing at the app that was deleted. Turn it off: on Windows, *Settings → Network & internet → Proxy → Use a proxy server*; on macOS, *System Settings → Network → the network in use → Details → Proxies*.

### Linux (Myntra Concord)

- **Clean uninstall (recommended):**
  - Fedora: `sudo dnf remove myntra-concord`
  - Debian 13 / Ubuntu 26.04: `sudo apt purge myntra-concord`
- **Package still installed, stuck offline:**
  ```bash
  sudo /usr/libexec/myntra-concord/MyntraConcordHelper --repair
  ```
- **Files manually deleted (emergency one-liner):**
  ```bash
  sudo sh -c 'systemctl disable --now myntra-concord-helper.service myntra-concord-bootguard.service 2>/dev/null; rm -f /etc/systemd/system/myntra-concord-helper.service /etc/systemd/system/myntra-concord-bootguard.service; systemctl daemon-reload 2>/dev/null; nft delete table inet myntra_killswitch 2>/dev/null; resolvectl revert myntra0 2>/dev/null; rm -rf /etc/myntra-concord /var/lib/myntra-concord /run/myntra-concord; true'
  ```

The repair tool source code is open and auditable in [`core/cmd/repair`](../core/cmd/repair).
