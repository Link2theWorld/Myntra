"""Installs, starts, watches and stops the app on a throwaway Mac."""

import ctypes
import json
import os
import pathlib
import plistlib
import signal
import struct
import subprocess
import sys
import time

import node
import seed
from clock import now
from screen import Film, picture
from usage import FolderPoll, Usage, ended

APP_ID = "io.github.link2theworld.myntra.concord"
INSTALLED = pathlib.Path("/Applications/Myntra Concord.app")
PROGRAMS = INSTALLED / "Contents/MacOS"
HELPER = pathlib.Path(
    "/Library/Application Support/Myntra Concord/MyntraConcordHelper"
)
CORES = {"mynthe", "concord"}
SETTINGS = "settings.plist"
SYSTEM_SETTINGS = f"Library/Preferences/{APP_ID}.plist"


def sudo(*command, check=True):
    return subprocess.run(
        ["sudo", "-n", *map(str, command)], check=check, capture_output=True, text=True
    )


class WatchedFilm(Film):
    """The screen as the system's own recorder hands it over."""

    def __init__(self, tool, path):
        self.path = pathlib.Path(path)
        self.path.unlink(missing_ok=True)
        self.process = subprocess.Popen([tool, str(path)], stdout=subprocess.PIPE)
        self.process.stdout.readline()
        for _ in range(100):
            if self.path.stat().st_size > 8:
                break
            time.sleep(0.05)
        self.frames = []

    def look(self):
        time.sleep(0.01)

    def moments(self, tell=False):
        self.process.terminate()
        self.process.wait()
        data = self.path.read_bytes()
        self.width, self.height = struct.unpack_from("<II", data)
        size = self.width * self.height * 4
        frames = []
        for at in range(8, len(data) - size - 7, size + 8):
            (shown,) = struct.unpack_from("<d", data, at)
            frames.append((shown, data[at + 8 : at + 8 + size]))
        self.before = frames[0][1]
        self.frames = frames[1:]
        return super().moments(tell)

    def picture(self, sample):
        return picture(sample, self.width, self.height)


class Screen:
    """Whole pictures alone; a film comes from the recorder."""

    def png(self):
        path = "/tmp/bench-shot.png"
        subprocess.run(["screencapture", "-x", path], check=False)
        return pathlib.Path(path).read_bytes()


class Macos:
    def __init__(self, work, data):
        self.work = pathlib.Path(work)
        self.data = pathlib.Path(data)
        self.process = None
        self.core = None
        self.node = None

    def open_stage(self):
        self.screen = Screen()
        self.watcher = str(self.work / "watch")
        source = pathlib.Path(__file__).with_name("watch.swift")
        subprocess.run(["swiftc", "-O", str(source), "-o", self.watcher], check=True)

    def close_stage(self):
        self.stop()
        self.open_network()
        if (self.work / "installed.txt").exists():
            self._put_back()
        if self.node:
            sudo("pkill", "-f", "bench/node.py", check=False)

    def open_node(self, port):
        route = subprocess.run(
            ["route", "-n", "get", "default"], capture_output=True, text=True
        ).stdout
        self.node_log = self.work / "node.log"
        command = ["sudo", "-n", sys.executable, node.__file__]
        command += ["--adapter", route.split("interface: ")[1].split()[0]]
        command += ["--port", str(port), "--log", str(self.node_log)]
        self.node = subprocess.Popen(command)
        for _ in range(100):
            if self.node_log.exists() and self.node_log.read_text():
                return
            time.sleep(0.1)
        raise RuntimeError("the node did not start")

    def node_notes(self, since=0.0, what=None):
        return node.notes(self.node_log, since, what)

    def use(self, build):
        """Renames [build] into Applications, which keeps its files in the
        system's cache, and runs its Helper."""
        self.stop()
        self.open_network()
        current = self.work / "installed.txt"
        if current.exists():
            if current.read_text() == str(build):
                return
            self._put_back()
        (build / INSTALLED.name).rename(INSTALLED)
        current.write_text(str(build))
        sudo(PROGRAMS / "MyntraConcordHelper", "install", "--owner-uid", os.getuid())
        time.sleep(2)

    def _put_back(self):
        sudo(HELPER, "uninstall", check=False)
        current = self.work / "installed.txt"
        INSTALLED.rename(pathlib.Path(current.read_text()) / INSTALLED.name)
        current.unlink()

    def open_network(self):
        if HELPER.exists():
            sudo(HELPER, "--release-kill-switch", check=False)

    def home(self, name):
        """The one the app always uses: another HOME would hide the keychain."""
        return pathlib.Path.home() / "Library/Application Support" / APP_ID

    def start(self, name):
        environment = {
            **os.environ,
            "FLCLASH_ACCEPT_DISCLAIMER": "1",
            "MYNTRA_BENCH": "1",
            "MYNTRA_BENCH_HOME": str(self.home(name)),
        }
        self._give_settings(self.home(name))
        log = open(self.work / "app.log", "ab")
        started = now()
        self.process = subprocess.Popen(
            [str(PROGRAMS / "Myntra Concord")],
            env=environment,
            stdout=log,
            stderr=log,
        )
        return started

    @staticmethod
    def _give_settings(home):
        """Hands the system the settings it keeps for the app, from the file
        other systems have or from what the last run left."""
        kept = home / SETTINGS
        given = home / seed.PREFERENCES
        if given.exists():
            kept.write_bytes(plistlib.dumps(json.loads(given.read_text())))
            given.unlink()
        subprocess.run(["defaults", "delete", APP_ID], capture_output=True)
        subprocess.run(["defaults", "import", APP_ID, str(kept)], check=True)

    def film(self):
        return WatchedFilm(self.watcher, self.work / "film.bin")

    def drop_caches(self):
        sudo("purge")

    def stop(self):
        process, self.process = self.process, None
        if process is None:
            return None
        if process.poll() is None:
            process.send_signal(signal.SIGTERM)
        took = ended(process, 15)
        if took is None:
            process.kill()
            process.wait()
        self.open_network()
        kept = self.home("") / SETTINGS
        subprocess.run(["defaults", "export", APP_ID, str(kept)], check=True)
        return took

    def _windows(self):
        script = (
            'tell application "System Events" to count windows of '
            f"(first process whose unix id is {self.process.pid})"
        )
        answer = subprocess.run(
            ["osascript", "-e", script], capture_output=True, text=True
        ).stdout.strip()
        return int(answer) if answer.isdigit() else 0

    def window(self):
        return self._windows() or None

    def close_window(self):
        script = (
            'tell application "System Events" to click button 1 of window 1 of '
            f"(first process whose unix id is {self.process.pid})"
        )
        subprocess.run(["osascript", "-e", script], check=True, capture_output=True)
        for _ in range(50):
            if self.window() is None:
                return True
            time.sleep(0.1)
        return False

    def pids(self):
        found = {"app": self.process.pid}
        listing = subprocess.run(
            ["ps", "-axo", "pid=,comm="], capture_output=True, text=True
        ).stdout
        for line in listing.splitlines():
            pid, path = line.strip().split(" ", 1)
            name = path.rsplit("/", 1)[-1]
            if name in CORES:
                found["core"] = int(pid)
                self.core = name.removesuffix(".exe")
            elif name == HELPER.name:
                found["helper"] = int(pid)
        return found

    def usage(self, pid):
        if self.process and pid == self.process.pid:
            return read_usage(pid)
        answer = sudo(sys.executable, __file__, pid).stdout
        return Usage(*json.loads(answer))

    def watch_files(self, folder):
        """With the system's own file of the app's settings, which it writes
        in its own time."""
        return FolderPoll(folder, [pathlib.Path.home() / SYSTEM_SETTINGS])


def read_usage(pid):
    """RUSAGE_INFO_V4 of libproc; its times are in ticks of the Mac's clock."""
    system = ctypes.CDLL("/usr/lib/libSystem.dylib")
    base = (ctypes.c_uint32 * 2)()
    system.mach_timebase_info(base)
    info = (ctypes.c_uint64 * 64)()
    at = now()
    if system.proc_pid_rusage(int(pid), 4, info):
        raise ProcessLookupError(pid)
    user, kernel, _, wakeups, _, _, resident, footprint = info[2:10]
    threads = subprocess.run(
        ["ps", "-M", "-p", str(pid)], capture_output=True, text=True
    ).stdout.count("\n")
    return Usage(
        at=at,
        cpu=(user + kernel) * base[0] / base[1] / 1e9,
        wakeups=wakeups,
        threads=threads - 1,
        written=info[19],
        pss=footprint // 1024,
        uss=footprint // 1024,
        rss=resident // 1024,
    )


if __name__ == "__main__":
    print(json.dumps(read_usage(sys.argv[1])))
