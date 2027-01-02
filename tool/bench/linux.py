"""Installs, starts, watches and stops the app on a throwaway Linux machine."""

import collections
import ctypes
import itertools
import json
import os
import pathlib
import re
import signal
import struct
import subprocess
import time

import node
from clock import now
from screen import Film, Screen
from usage import Usage, ended

INSTALLED = pathlib.Path("/usr/libexec/myntra-concord")
BINARY = INSTALLED / "myntra-concord"
HELPER = INSTALLED / "MyntraConcordHelper"
APP_ID = "io.github.link2theworld.myntra.concord"
UNITS = ["myntra-concord-helper.service", "myntra-concord-bootguard.service"]
TABLE = ["inet", "myntra_killswitch"]
FRAME_BUFFER = "/dev/shm/bench-screen"
DISPLAY = ":77"
CORES = {"mynthe", "concord"}


def sudo(*command, check=True, **options):
    return subprocess.run(
        ["sudo", "-n", *map(str, command)],
        check=check,
        capture_output=True,
        text=True,
        **options,
    )


class Linux:
    def __init__(self, work, data):
        self.work = pathlib.Path(work)
        self.data = pathlib.Path(data)
        self.process = None
        self.core = None
        self.stage = []
        self.node = None

    def open_stage(self):
        """A screen, a window manager, a tray and an unlocked key store."""
        pathlib.Path(FRAME_BUFFER).mkdir(exist_ok=True)
        os.environ["DISPLAY"] = DISPLAY
        os.environ["XDG_CURRENT_DESKTOP"] = "KDE"
        self._stage(
            "Xvfb",
            DISPLAY,
            "-screen",
            "0",
            "1280x860x24",
            "-fbdir",
            FRAME_BUFFER,
            "-nolisten",
            "tcp",
        )
        file = pathlib.Path(FRAME_BUFFER) / "Xvfb_screen0"
        for _ in range(100):
            time.sleep(0.1)
            if file.exists() and any(file.read_bytes()[:100]):
                break
        self.screen = Screen(file)
        self._stage("openbox")
        self._stage("python3", pathlib.Path(__file__).with_name("tray.py"))
        keys = subprocess.Popen(
            ["gnome-keyring-daemon", "--unlock", "--components=secrets"],
            stdin=subprocess.PIPE,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        keys.communicate(b"bench\n")
        time.sleep(1)

    def _stage(self, *command):
        self.stage.append(
            subprocess.Popen(
                list(map(str, command)),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        )

    def close_stage(self):
        self.stop()
        self.open_network()
        if self.node:
            sudo("pkill", "-f", "bench/node.py", check=False)
        for process in reversed(self.stage):
            process.terminate()

    def open_node(self, port):
        route = json.loads(
            subprocess.run(
                ["ip", "-j", "route", "show", "default"],
                capture_output=True,
                text=True,
            ).stdout
        )[0]
        resolvers = re.findall(
            r"^nameserver ([\d.]+)",
            pathlib.Path("/run/systemd/resolve/resolv.conf").read_text(),
            re.M,
        )
        self.node_log = self.work / "node.log"
        self.node = subprocess.Popen(
            [
                "sudo",
                "-n",
                "python3",
                str(pathlib.Path(__file__).with_name("node.py")),
                "--address",
                "0.0.0.0",
                "--port",
                str(port),
                "--adapter",
                route["dev"],
                "--resolver",
                resolvers[0] if resolvers else "8.8.8.8",
                "--log",
                str(self.node_log),
            ]
        )
        for _ in range(100):
            if self.node_log.exists() and self.node_log.read_text():
                return
            time.sleep(0.1)
        raise RuntimeError("the node did not start")

    def node_notes(self, since=0.0, what=None):
        return node.notes(self.node_log, since, what)

    def use(self, build):
        """Puts [build] where a package installs the app and runs its Helper.

        One mount at a time, and a private one: a second on top of a shared one
        would also cover the folder the first came from.
        """
        self.stop()
        self.open_network()
        sudo("systemctl", "stop", *UNITS, check=False)
        while f" {INSTALLED} " in pathlib.Path("/proc/self/mountinfo").read_text():
            sudo("umount", "-l", INSTALLED)
        sudo("mkdir", "-p", INSTALLED)
        sudo("mount", "--bind", "--make-private", build, INSTALLED)
        if not os.path.samefile(INSTALLED, build):
            raise RuntimeError(f"{build} is not in place")
        sudo(HELPER, "install", "--owner-uid", os.getuid())
        for _ in range(50):
            state = subprocess.run(
                ["systemctl", "is-active", UNITS[0]], capture_output=True, text=True
            ).stdout.strip()
            if state == "active":
                return
            time.sleep(0.1)
        raise RuntimeError(f"the Helper is {state}")

    def open_network(self):
        rules = sudo("nft", "list", "table", *TABLE, check=False).stdout
        if "policy drop" in rules:
            sudo("pkill", "-9", "-x", "|".join(CORES), check=False)
            sudo(HELPER, "--repair", check=False)
            sudo("nft", "delete", "table", *TABLE, check=False)

    def home(self, name):
        return self.data / name / APP_ID

    def start(self, name):
        """Starts the app on the data folder [name] and says when it did."""
        environment = {
            **os.environ,
            "XDG_DATA_HOME": str(self.data / name),
            "FLCLASH_ACCEPT_DISCLAIMER": "1",
            "MYNTRA_BENCH": "1",
            "MYNTRA_BENCH_HOME": str(self.home(name)),
        }
        log = open(self.work / "app.log", "ab")
        started = now()
        self.process = subprocess.Popen(
            [str(BINARY)], env=environment, stdout=log, stderr=log
        )
        return started

    def film(self):
        return Film(self.screen)

    def drop_caches(self):
        sudo("sh", "-c", "sync; echo 3 > /proc/sys/vm/drop_caches")

    def stop(self):
        """Asks the app to quit as a session's end does."""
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
        return took

    def window(self):
        found = subprocess.run(
            [
                "xdotool",
                "search",
                "--onlyvisible",
                "--pid",
                str(self.process.pid),
            ],
            capture_output=True,
            text=True,
        ).stdout.split()
        return found[-1] if found else None

    def close_window(self):
        """The close button: the app stays, in the tray if there is one."""
        window = self.window()
        subprocess.run(["wmctrl", "-i", "-c", window], check=True)
        for _ in range(50):
            if self.window() is None:
                return True
            time.sleep(0.1)
        return False

    def drag_window(self):
        """Moves the window in ten steps, as a hand on its title does."""
        window = self.window()
        for step in range(10):
            subprocess.run(
                ["xdotool", "windowmove", window, str(60 + step * 4), "50"], check=True
            )
            time.sleep(0.05)

    def pids(self):
        """The app, its Core and its Helper."""
        found = {"app": self.process.pid}
        for entry in pathlib.Path("/proc").iterdir():
            if not entry.name.isdigit():
                continue
            try:
                name = (entry / "comm").read_text().strip()
            except OSError:
                continue
            if name in CORES:
                found["core"] = int(entry.name)
                self.core = name
            elif name.startswith("MyntraConcordH"):
                found["helper"] = int(entry.name)
        return found

    def usage(self, pid):
        return read_usage(pid)

    def watch_files(self, folder):
        return FileWatch(folder)

    def trace(self):
        return Trace(self.process.pid, self.work / "trace.txt")


def read_usage(pid):
    """What the kernel says a process used up to now."""
    script = (
        f"cd /proc/{pid} && for task in task/*; do "
        'echo "$task $(cat $task/schedstat)'
        ' $(grep -h ^voluntary $task/status) $(cat $task/comm)"; '
        "done; echo ==; cat io; echo ==; cat smaps_rollup"
    )
    parts = sudo("sh", "-c", script, check=False).stdout.split("==")
    tasks = {
        int(task): (re.sub(r"[-.:]?\d+$", "", name), int(cpu) / 1e9, int(wakeups))
        for task, cpu, wakeups, name in re.findall(
            r"^task/(\d+) (\d+) \d+ \d+ voluntary_ctxt_switches:\s+(\d+) (.*)$",
            parts[0],
            re.M,
        )
    }
    io = dict(re.findall(r"(\w+): (\d+)", parts[1]))
    memory = dict(re.findall(r"(\w+): +(\d+) kB", parts[2]))
    return Usage(
        at=now(),
        cpu=sum(cpu for _, cpu, _ in tasks.values()),
        wakeups=sum(wakeups for _, _, wakeups in tasks.values()),
        threads=len(tasks),
        written=int(io["write_bytes"]),
        pss=int(memory["Pss"]),
        uss=int(memory["Private_Clean"]) + int(memory["Private_Dirty"]),
        rss=int(memory["Rss"]),
        tasks=tasks,
    )


class FileWatch:
    """Counts what is written under a folder with inotify, which costs the app
    nothing."""

    MODIFIED, CLOSED, MOVED, MADE, GONE = 0x2, 0x8, 0x80, 0x100, 0x200

    def __init__(self, folder):
        self.libc = ctypes.CDLL(None, use_errno=True)
        self.handle = self.libc.inotify_init1(os.O_NONBLOCK)
        self.folders = {}
        self.counts = collections.Counter()
        for path, _, _ in os.walk(folder):
            self._add(path)
        self.root = str(folder)

    def _add(self, path):
        mask = self.MODIFIED | self.CLOSED | self.MOVED | self.MADE | self.GONE
        watch = self.libc.inotify_add_watch(self.handle, os.fsencode(path), mask)
        if watch >= 0:
            self.folders[watch] = path

    def read(self):
        while True:
            try:
                data = os.read(self.handle, 1 << 20)
            except BlockingIOError:
                return
            at = 0
            while at < len(data):
                watch, mask, _, size = struct.unpack("iIII", data[at : at + 16])
                name = os.fsdecode(data[at + 16 : at + 16 + size].rstrip(b"\0"))
                at += 16 + size
                path = os.path.join(self.folders.get(watch, "?"), name)
                if mask & self.MADE and mask & 0x40000000:
                    self._add(path)
                kind = {
                    self.MODIFIED: "modified",
                    self.CLOSED: "closed",
                    self.MOVED: "moved in",
                    self.MADE: "made",
                    self.GONE: "deleted",
                }.get(mask & 0xFFF, str(mask & 0xFFF))
                self.counts[(os.path.relpath(path, self.root), kind)] += 1

    def close(self):
        self.read()
        os.close(self.handle)
        return {f"{path} {kind}": count for (path, kind), count in self.counts.items()}


class Trace:
    """Reads the app's system calls: what it asks the Core and what it writes.

    Slows the app down, so nothing is timed meanwhile.
    """

    def __init__(self, pid, path):
        self.path = pathlib.Path(path)
        self.process = subprocess.Popen(
            [
                "sudo",
                "-n",
                "strace",
                "-f",
                "-ttt",
                "-y",
                "-s",
                "9000",
                "-e",
                "trace=write,writev,pwrite64,pwritev,sendto,sendmsg,recvfrom,"
                "recvmsg,read,readv,rename,renameat,renameat2,fsync,fdatasync,"
                "unlink,unlinkat,ftruncate,openat",
                "-e",
                "status=successful",
                "-o",
                str(self.path),
                "-p",
                str(pid),
            ],
            stderr=subprocess.DEVNULL,
        )
        time.sleep(1.5)

    def close(self):
        sudo("pkill", "-INT", "-x", "strace", check=False)
        self.process.wait(20)
        sudo("chmod", "644", self.path)
        return self.path

    @staticmethod
    def read(path, since=None, until=None):
        """Requests to the Core by method, messages from it, and file writes."""
        asked, told, files = (
            collections.Counter(),
            collections.Counter(),
            collections.Counter(),
        )
        call = re.compile(r"^(?:\d+ +)?([\d.]+) (\w+)\((.*)$")
        method = re.compile(r'\\"method\\":\\"([\w.]+)\\"')
        event = re.compile(
            r'\\"method\\":\\"\$/event\\",\\"params\\":\{\\"sub\\":(\d+)'
        )
        for line in open(path, errors="replace"):
            found = call.match(line)
            if not found:
                continue
            at, name, rest = float(found[1]), found[2], found[3]
            if since and at < since or until and at > until:
                continue
            if name in ("sendto", "sendmsg", "write", "writev") and "jsonrpc" in rest:
                asked.update(method.findall(rest))
                continue
            if name.startswith(("recv", "read")):
                if "jsonrpc" in rest:
                    told.update(f"event {sub}" for sub in event.findall(rest))
                continue
            target = re.search(r"<(/[^>]+)>", rest) or re.search(r'"(/[^"]+)"', rest)
            if name.startswith("rename"):
                names = re.findall(r'"(/[^"]+)"', rest)
                target = names[-1] if names else None
            else:
                target = target[1] if target else None
            if target is None or target.startswith(
                ("/proc", "/sys", "/dev", "/run", "/memfd")
            ):
                continue
            if name == "openat" and "O_WRONLY" not in rest and "O_RDWR" not in rest:
                continue
            if name.startswith("write") and "<socket" in rest[:40]:
                continue
            files[f"{name} {target}"] += 1
        return {"asked": asked, "told": told, "files": files}

    @staticmethod
    def talk(path, since, until):
        """Each request to the Core: when it went, its method and how long the
        answer took."""
        line_of = re.compile(r"^(?:\d+ +)?([\d.]+) (\w+)\((.*)$")
        message = re.compile(
            r'\\"jsonrpc\\":\\"2\.0\\",\\"id\\":(\d+),'
            r'(?:\\"method\\":\\"([\w.]+)\\"|\\"(?:result|error))'
        )
        asked = {}
        for line in open(path, errors="replace"):
            found = line_of.match(line)
            if not found or not since <= float(found[1]) <= until:
                continue
            for key, method in message.findall(found[3]):
                if method:
                    asked[key] = [float(found[1]), method, None]
                elif key in asked and asked[key][2] is None:
                    asked[key][2] = float(found[1]) - asked[key][0]
        return list(asked.values())

    @staticmethod
    def heard(path):
        """A few lines of what came in, to check the reading of them by."""
        with open(path, errors="replace") as lines:
            found = (
                line[:300]
                for line in lines
                if re.search(r"\b(read|recv)\w*\(\d+<(socket|UNIX|/run|/tmp)", line)
                or "resumed" in line
            )
            return list(itertools.islice(found, 12))
