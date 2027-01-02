"""Installs, starts, watches and stops the app on a throwaway Windows machine."""

import asyncio
import ctypes
import os
import pathlib
import struct
import subprocess
import threading
import time
from ctypes import wintypes

import node
import seed
from clock import now
from screen import STEP, Film, picture
from usage import FolderPoll, Usage, ended

APP_ID = "io.github.link2theworld.myntra.concord"
INSTALLED = pathlib.Path(os.environ.get("ProgramFiles", "")) / "Myntra Concord"
BINARY = INSTALLED / "Myntra Concord.exe"
HELPER = INSTALLED / "MyntraConcordHelper.exe"
SERVICE = "MyntraConcordHelper"
CORES = {"mynthe.exe", "concord.exe"}
WM_CLOSE = 0x10
SET_WALLPAPER = 20
MINIMIZE_ALL = "(New-Object -ComObject Shell.Application).MinimizeAll()"

user32 = ctypes.WinDLL("user32", use_last_error=True)
gdi32 = ctypes.WinDLL("gdi32", use_last_error=True)
ntdll = ctypes.WinDLL("ntdll")
HANDLE = ctypes.c_void_p
for library, name, result, arguments in [
    (user32, "GetDC", HANDLE, [HANDLE]),
    (user32, "IsWindowVisible", wintypes.BOOL, [HANDLE]),
    (user32, "GetWindowThreadProcessId", wintypes.DWORD, [HANDLE, HANDLE]),
    (
        user32,
        "PostMessageW",
        wintypes.BOOL,
        [HANDLE, wintypes.UINT, HANDLE, HANDLE],
    ),
    (gdi32, "CreateCompatibleDC", HANDLE, [HANDLE]),
    (
        gdi32,
        "CreateDIBSection",
        HANDLE,
        [HANDLE, HANDLE, wintypes.UINT, HANDLE, HANDLE, wintypes.DWORD],
    ),
    (gdi32, "SelectObject", HANDLE, [HANDLE, HANDLE]),
    (gdi32, "SetStretchBltMode", ctypes.c_int, [HANDLE, ctypes.c_int]),
    (
        gdi32,
        "StretchBlt",
        wintypes.BOOL,
        [HANDLE, *[ctypes.c_int] * 4, HANDLE, *[ctypes.c_int] * 4, wintypes.DWORD],
    ),
    (gdi32, "GdiFlush", wintypes.BOOL, []),
]:
    function = getattr(library, name)
    function.restype, function.argtypes = result, arguments


class Screen:
    SOURCE_COPY = 0xCC0020

    def __init__(self):
        user32.SetProcessDPIAware()
        self.width = user32.GetSystemMetrics(0)
        self.height = user32.GetSystemMetrics(1)
        self.desktop = user32.GetDC(None)
        self.small = self._canvas(self.width // STEP, self.height // STEP)
        self.large = self._canvas(self.width, self.height)

    def _canvas(self, width, height):
        context = gdi32.CreateCompatibleDC(self.desktop)
        head = struct.pack("<IiiHHIIiiII", 40, width, -height, 1, 32, 0, 0, 0, 0, 0, 0)
        bits = ctypes.c_void_p()
        bitmap = gdi32.CreateDIBSection(
            context, ctypes.c_char_p(head), 0, ctypes.byref(bits), None, 0
        )
        gdi32.SelectObject(context, bitmap)
        gdi32.SetStretchBltMode(context, 3)
        return context, bits.value, width, height

    def _copy(self, canvas):
        context, bits, width, height = canvas
        gdi32.StretchBlt(
            context,
            *(0, 0, width, height),
            self.desktop,
            *(0, 0, self.width, self.height),
            self.SOURCE_COPY,
        )
        gdi32.GdiFlush()
        return ctypes.string_at(bits, width * height * 4)

    def sample(self):
        return self._copy(self.small)

    def png(self, sample=None):
        canvas = self.large if sample is None else self.small
        data = self._copy(canvas) if sample is None else sample
        return picture(data, canvas[2], canvas[3])


def run(*command, check=True):
    return subprocess.run(
        list(map(str, command)), check=check, capture_output=True, text=True
    )


class Windows:
    def __init__(self, work, data):
        self.work = pathlib.Path(work)
        self.data = pathlib.Path(data)
        self.process = None
        self.core = None
        self.stays = False

    def open_stage(self):
        """A plain desktop: the runner's own console scrolls and would count."""
        user32.SystemParametersInfoW(SET_WALLPAPER, 0, "", 3)
        run("powershell.exe", "-NoProfile", "-Command", MINIMIZE_ALL)
        time.sleep(2)
        self.screen = Screen()

    def close_stage(self):
        self.stop()
        self.open_network()

    def open_node(self, port):
        self.node_log = self.work / "node.log"
        ready = threading.Event()
        threading.Thread(
            target=lambda: asyncio.run(
                node.serve("127.0.0.1", port, self.node_log, None, ready=ready)
            ),
            daemon=True,
        ).start()
        if not ready.wait(10):
            raise RuntimeError("the node did not start")

    def node_notes(self, since=0.0, what=None):
        return node.notes(self.node_log, since, what)

    def use(self, build):
        """Renames [build] to where the installer puts the app, which keeps its
        files in the system's cache, and runs its Helper."""
        self.stop()
        self.open_network()
        current = INSTALLED / "bench-build.txt"
        if current.exists():
            if current.read_text() == str(build):
                return
            run("sc.exe", "stop", SERVICE, check=False)
            back = pathlib.Path(current.read_text())
            self._rename(INSTALLED, back)
        self._rename(build, INSTALLED)
        # The app takes its Helper only beside what the installer left there.
        (INSTALLED / "unins000.exe").touch()
        current.write_text(str(build))
        account = run("whoami.exe", "/user", "/fo", "csv", "/nh").stdout
        sid = account.split(",")[-1].strip().strip('"')
        run(HELPER, "install", "--owner-sid", sid)
        time.sleep(1)

    @staticmethod
    def _rename(source, target):
        for _ in range(100):
            try:
                source.rename(target)
                return
            except PermissionError:
                time.sleep(0.2)
        source.rename(target)

    def open_network(self):
        if HELPER.exists():
            run(HELPER, "--release-kill-switch", check=False)

    def home(self, name):
        return self.data / name / APP_ID

    def start(self, name):
        environment = {
            **os.environ,
            "APPDATA": str(self.data / name),
            "FLCLASH_ACCEPT_DISCLAIMER": "1",
            "MYNTRA_BENCH": "1",
            "MYNTRA_BENCH_HOME": str(self.home(name)),
        }
        settings = (self.home(name) / seed.PREFERENCES).read_text(encoding="utf-8")
        self.stays = 'minimizeOnExit\\":false' not in settings.replace(" ", "")
        log = open(self.work / "app.log", "ab")
        started = now()
        self.process = subprocess.Popen(
            [str(BINARY)],
            env=environment,
            stdout=log,
            stderr=log,
        )
        return started

    def film(self):
        return Film(self.screen)

    def drop_caches(self):
        """Empties the standby list, where the files of a closed app stay."""
        command = ctypes.c_int(4)
        privilege = ctypes.c_bool()
        ntdll.RtlAdjustPrivilege(13, True, False, ctypes.byref(privilege))
        ntdll.NtSetSystemInformation(80, ctypes.byref(command), 4)

    def stop(self):
        """Closes the window, which quits an app told not to stay in the tray.
        Any other is ended and its block opened."""
        process, self.process = self.process, None
        if process is None:
            return None
        window = self._window_of(process.pid)
        if window and not self.stays:
            user32.PostMessageW(window, WM_CLOSE, None, None)
        elif process.poll() is None:
            process.kill()
        took = ended(process, 15)
        if took is None:
            process.kill()
        for name in CORES:
            run("taskkill.exe", "/F", "/IM", name, check=False)
        self.open_network()
        return None if self.stays else took

    def _window_of(self, pid):
        found = []

        @ctypes.WINFUNCTYPE(wintypes.BOOL, HANDLE, HANDLE)
        def collect(window, _):
            owner = wintypes.DWORD()
            user32.GetWindowThreadProcessId(window, ctypes.byref(owner))
            if owner.value == pid and user32.IsWindowVisible(window):
                found.append(window)
            return True

        user32.EnumWindows(collect, None)
        return found[0] if found else None

    def window(self):
        return self._window_of(self.process.pid)

    def close_window(self):
        user32.PostMessageW(self.window(), WM_CLOSE, None, None)
        for _ in range(50):
            if self.window() is None:
                return True
            time.sleep(0.1)
        return False

    def pids(self):
        found = {"app": self.process.pid}
        for line in run("tasklist.exe", "/fo", "csv", "/nh").stdout.splitlines():
            name, pid = line.replace('"', "").split(",")[:2]
            if name in CORES:
                found["core"] = int(pid)
                self.core = name.removesuffix(".exe")
            elif name == f"{SERVICE}.exe":
                found["helper"] = int(pid)
        return found

    def usage(self, pid):
        size = ctypes.c_ulong(1 << 22)
        buffer = ctypes.create_string_buffer(size.value)
        at = now()
        if ntdll.NtQuerySystemInformation(5, buffer, size, ctypes.byref(size)):
            raise OSError("no process information")
        offset = 0
        while True:
            entry = memoryview(buffer)[offset:]
            following, threads = struct.unpack_from("<II", entry, 0)
            if struct.unpack_from("<Q", entry, 0x50)[0] == pid:
                break
            if not following:
                raise ProcessLookupError(pid)
            offset += following
        user, kernel = struct.unpack_from("<qq", entry, 0x28)
        tasks = {}
        for index in range(threads):
            at_thread = 0x100 + index * 0x50
            busy = sum(struct.unpack_from("<qq", entry, at_thread)) / 1e7
            thread = struct.unpack_from("<Q", entry, at_thread + 0x30)[0]
            switches = struct.unpack_from("<I", entry, at_thread + 0x40)[0]
            tasks[thread] = ("", busy, switches)
        working = struct.unpack_from("<Q", entry, 0x90)[0]
        private = struct.unpack_from("<Q", entry, 0xC8)[0]
        written = struct.unpack_from("<q", entry, 0xF0)[0]
        return Usage(
            at=at,
            cpu=(user + kernel) / 1e7,
            wakeups=sum(switches for _, _, switches in tasks.values()),
            threads=threads,
            written=written,
            pss=working // 1024,
            uss=private // 1024,
            rss=working // 1024,
            tasks=tasks,
        )

    def watch_files(self, folder):
        return FolderPoll(folder)
