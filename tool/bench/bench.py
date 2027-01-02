"""Measures the app as it ships against an earlier build of it.

    bench.py boot   the first screen and the first request through the line
    bench.py idle   what the app does while nobody touches it
    bench.py calls  what it asks the Core and writes, action by action
    bench.py ui     how long frames take
    bench.py report the tables of every result in a folder

Each takes the machine over, so it runs on a GitHub runner only. README.md says
what the numbers mean and how to read the noise.
"""

import argparse
import asyncio
import contextlib
import json
import os
import pathlib
import platform
import signal
import subprocess
import sys
import tempfile
import threading
import time

import report
import seed
from clock import now
from hand import Hand
from usage import Tally

PORT = 18443
RECORD = ("203.0.113.10", 80)


def say(*words):
    print(f"[{time.strftime('%H:%M:%S')}]", *words, flush=True)


class Knocks:
    """A program that wants the network all the time: it opens the record
    address every 20 ms and lets the node note the one that got there."""

    def __init__(self, tag, pace=0.02, patience=1.0):
        self.tag = tag
        self.pace = pace
        self.patience = patience
        self.stopped = threading.Event()
        self.thread = threading.Thread(target=lambda: asyncio.run(self._run()))
        self.thread.start()

    async def _knock(self, index):
        with contextlib.suppress(OSError, asyncio.TimeoutError, EOFError):
            async with asyncio.timeout(self.patience):
                reader, writer = await asyncio.open_connection(*RECORD)
                try:
                    request = f"GET /{self.tag}/{index} HTTP/1.1\r\nHost: record\r\n\r\n"
                    writer.write(request.encode())
                    await reader.read(64)
                finally:
                    writer.close()

    async def _run(self):
        index = 0
        tasks = set()
        while not self.stopped.is_set():
            task = asyncio.ensure_future(self._knock(index))
            tasks.add(task)
            task.add_done_callback(tasks.discard)
            index += 1
            await asyncio.sleep(self.pace)
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)

    def stop(self):
        self.stopped.set()
        self.thread.join()


def until(condition, seconds, pace=0.1):
    end = now() + seconds
    while now() < end:
        found = condition()
        if found:
            return found
        time.sleep(pace)
    return None


def wait_for_line(machine, since, seconds=40):
    """Knocks until the line carries something."""
    knocks = Knocks("ready", pace=0.1)
    try:
        return until(lambda: machine.node_notes(since, "record"), seconds)
    finally:
        knocks.stop()


def prepare(machine, name, servers, **app):
    """Lets the app make its own database, then gives it subscriptions.

    The app runs once more on them, so that what it only does once is done.
    """
    say("prepare", name)
    home = machine.home(name)
    seed.clean(home)
    seed.write_preferences(home, **app)
    since = machine.start(name)
    if not until(lambda: (home / seed.DATABASE).exists(), 30):
        raise RuntimeError("the app made no database")
    until(machine.window, 30)
    time.sleep(3)
    machine.stop()
    first = seed.add_profiles(home, servers, PORT)
    seed.write_preferences(home, current=first, **app)
    since = machine.start(name)
    if not wait_for_line(machine, since):
        raise RuntimeError("the app did not connect")
    time.sleep(6)
    machine.stop()
    kept = machine.data / f"{name}-kept"
    seed.copy(home, kept)
    return kept


def restore(machine, name):
    seed.copy(machine.data / f"{name}-kept", machine.home(name))


def boot_once(machine, name, cold, least, pictures=None):
    restore(machine, name)
    if cold:
        machine.drop_caches()
        time.sleep(0.5)
    film = machine.film()
    knocks = Knocks("boot")
    try:
        started = machine.start(name)
        connected = None
        end = started + 45
        while now() < end:
            film.look()
            time.sleep(0.002)
            if connected is None:
                notes = machine.node_notes(started, "record")
                if notes:
                    connected = notes[0][0]
                    end = min(end, max(connected + 3, started + least))
    finally:
        knocks.stop()
    moments = film.moments(tell=pictures is not None)
    result = {
        key: None if at is None else round((at - started) * 1000, 1)
        for key, at in {**moments, "connected": connected}.items()
    }
    if pictures:
        for key, at in moments.items():
            if at is not None:
                (pictures / f"{key}.png").write_bytes(film.picture_at(at))
        (pictures / "end.png").write_bytes(machine.screen.png())
        story = [
            [round((at - started) * 1000, 1), round(shown, 3), round(left, 3)]
            for at, shown, left in film.story
        ]
        (pictures / "story.json").write_text(json.dumps(story))
    machine.pids()
    result["core"] = machine.core
    quit_in = machine.stop()
    result["quit"] = None if quit_in is None else round(quit_in * 1000, 1)
    return result


def boot(machine, builds, args):
    """Every build takes turns, twice ten times cold and warm."""
    results = []
    # Windows has no signal to quit by, only the close button.
    quits = {"minimizeOnExit": False} if sys.platform == "win32" else {}
    for name, build in builds.items():
        machine.use(build)
        for size in args.profiles:
            prepare(machine, f"{name}-{size}", [1] * size, **quits)
    for group in range(args.groups):
        for turn in range(args.turns):
            for name, build in builds.items():
                machine.use(build)
                # What starts first after a new build is put in place starts
                # slower, so the sizes take turns at it.
                for size in args.profiles[:: -1 if turn % 2 else 1]:
                    for cold in (False,) if args.warm else (True, False):
                        folder = None
                        if group == 0 and turn == 0:
                            folder = args.out / f"boot-{name}-{size}-{cold}"
                            folder.mkdir(parents=True, exist_ok=True)
                        result = boot_once(
                            machine, f"{name}-{size}", cold, args.film, folder
                        )
                        say("boot", name, size, "cold" if cold else "warm", result)
                        results.append(
                            {
                                "build": name,
                                "profiles": size,
                                "cold": cold,
                                "group": group,
                                "turn": turn,
                                **result,
                            }
                        )
                        (args.out / "boot.json").write_text(json.dumps(results))
                        time.sleep(args.rest)
    return results


def idle(machine, builds, args):
    """Connected, then left alone, with and without the window on the screen."""
    results = []
    for name, build in builds.items():
        machine.use(build)
        prepare(machine, f"{name}-idle", [30], **at_level(args.log_level))
    for index in range(args.groups * args.turns):
        group, turn = divmod(index, args.turns)
        for name, build in builds.items():
            machine.use(build)
            restore(machine, f"{name}-idle")
            since = machine.start(f"{name}-idle")
            if not wait_for_line(machine, since):
                raise RuntimeError("the app did not connect")
            time.sleep(5)
            if args.hidden and not machine.close_window():
                raise RuntimeError("the window did not go")
            knocks = Knocks("idle", pace=args.traffic) if args.traffic else None
            time.sleep(args.settle)
            pids = machine.pids()
            watch = machine.watch_files(machine.home(f"{name}-idle"))
            tallies = {who: Tally(machine.usage(pid)) for who, pid in pids.items()}
            began = now()
            end = began + args.seconds
            memory = []
            while now() < end:
                time.sleep(min(10, max(0, end - now())))
                watch.read()
                for who, pid in pids.items():
                    tallies[who].add(machine.usage(pid))
                app = tallies["app"].last
                say(round(now() - began), app.pss, len(machine.node_notes(began)))
                if len(memory) < (now() - began) / 60:
                    memory.append([round(app.at - began), app.pss, app.uss])
            files = watch.close()
            if knocks:
                knocks.stop()
            result = {
                "build": name,
                "core_name": machine.core,
                "group": group,
                "turn": turn,
                "hidden": args.hidden,
                "traffic": args.traffic,
                "seconds": round(now() - began, 1),
                "files": files,
                "memory": memory,
                "carried": len(machine.node_notes(began, "carry")),
            }
            for who, tally in tallies.items():
                result[who] = tally.result()
            (args.out / f"idle-{name}-{index}.png").write_bytes(machine.screen.png())
            machine.stop()
            say("idle", json.dumps(result, ensure_ascii=False))
            results.append(result)
            (args.out / "idle.json").write_text(json.dumps(results))
            time.sleep(args.rest)
    return results


def at_level(level, **app):
    return {"patch": {"log-level": level}, **app}


def hand_on(machine, name):
    since = machine.start(name)
    hand = until(Hand.reach, 30)
    if hand is None:
        raise RuntimeError("the hand did not open")
    if not wait_for_line(machine, since):
        raise RuntimeError("the app did not connect")
    until(machine.window, 30)
    time.sleep(3)
    machine.pids()
    say(name, "runs on", machine.core)
    return hand


def look_around(machine, builds, args):
    """Walks through the app and keeps what each screen says, to write the
    scenes by."""
    import scenes

    results = []
    for name, build in builds.items():
        machine.use(build)
        prepare(machine, f"{name}-ui", [args.servers], **at_level(args.log_level))
        hand = hand_on(machine, f"{name}-ui")
        for step in json.loads(pathlib.Path(args.steps).read_text()):
            try:
                if step["do"] == "flood":
                    answer = scenes.flood(step["count"], "look", step["port"])
                else:
                    answer = hand.ask(**step)
            except RuntimeError as error:
                answer = f"failed: {error}"
            time.sleep(1.5)
            index = len(results)
            picture = args.out / f"look-{name}-{index:02d}.png"
            picture.write_bytes(machine.screen.png())
            results.append(
                {
                    "build": name,
                    "step": step,
                    "answer": answer,
                    "texts": hand.ask(do="texts"),
                    "names": hand.ask(do="names"),
                    "lists": hand.ask(do="lists"),
                }
            )
            say(name, index, step, answer)
            (args.out / "look.json").write_text(
                json.dumps(results, ensure_ascii=False), encoding="utf-8"
            )
        machine.stop()
    return results


def describe():
    """The machine, for the head of the tables."""
    if sys.platform == "win32":
        command = (
            "$c = Get-CimInstance Win32_Processor; $v = Get-CimInstance "
            "Win32_VideoController; $m = (Get-CimInstance Win32_ComputerSystem)"
            ".TotalPhysicalMemory; \"$($c.Name); $([math]::Round($m / 1GB)) GB; "
            "$($v.Name)\""
        )
        words = ["powershell", "-NoProfile", "-Command", command]
    elif sys.platform == "darwin":
        words = ["sysctl", "-n", "machdep.cpu.brand_string", "hw.memsize"]
    else:
        words = ["sh", "-c", "grep -m1 'model name' /proc/cpuinfo; free -g | grep Mem"]
    said = subprocess.run(words, capture_output=True, text=True).stdout
    return {
        "system": platform.platform(),
        "processors": os.cpu_count(),
        "hardware": " ".join(said.split()),
    }


def give_up(*_):
    raise TimeoutError("the run took longer than it was given")


def machine_here():
    if sys.platform == "darwin":
        from macos import Macos

        return Macos
    if sys.platform == "win32":
        from windows import Windows

        return Windows
    from linux import Linux

    return Linux


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("what")
    parser.add_argument("folder", nargs="?")
    parser.add_argument("--build", action="append", default=[], help="name=folder")
    parser.add_argument("--out", type=pathlib.Path, default=pathlib.Path("result"))
    parser.add_argument(
        "--work", default=os.path.join(tempfile.gettempdir(), "bench-work")
    )
    parser.add_argument("--groups", type=int, default=2)
    parser.add_argument("--turns", type=int, default=10)
    parser.add_argument("--profiles", type=int, nargs="*", default=[1])
    parser.add_argument("--hidden", action="store_true")
    parser.add_argument("--traffic", type=float, default=0)
    parser.add_argument("--settle", type=float, default=60)
    parser.add_argument("--seconds", type=float, default=600)
    parser.add_argument("--servers", type=int, default=3000)
    parser.add_argument("--log-level", default="error")
    parser.add_argument("--warm", action="store_true", help="boot without cold starts")
    parser.add_argument("--rest", type=float, default=0, help="offline between turns")
    parser.add_argument(
        "--most",
        type=float,
        default=0,
        help="minutes after which to give up and open the network",
    )
    parser.add_argument("--film", type=float, default=6, help="seconds, at least")
    parser.add_argument("--lines", type=int, default=5000)
    parser.add_argument("--rebuilds", action="store_true", help="of a debug build")
    parser.add_argument("--steps", help="a file of what to ask the hand")
    args = parser.parse_args()
    if args.what == "report":
        print(report.write(pathlib.Path(args.folder)))
        return
    if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        sys.exit("The bench takes the machine over: a GitHub runner only.")
    import scenes

    todo = {
        "boot": boot,
        "idle": idle,
        "look": look_around,
        "calls": scenes.calls,
        "ui": scenes.ui,
    }[args.what]
    builds = {}
    for entry in args.build:
        name, _, folder = entry.partition("=")
        builds[name] = pathlib.Path(folder).resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "machine.json").write_text(json.dumps(describe()))
    seed.clean(args.work)
    machine = machine_here()(args.work, pathlib.Path(args.work) / "data")
    if args.most and hasattr(signal, "SIGALRM"):
        signal.signal(signal.SIGALRM, give_up)
        signal.alarm(int(args.most * 60))
    try:
        machine.open_stage()
        machine.open_node(PORT)
        results = todo(machine, builds, args)
    except BaseException:
        with contextlib.suppress(Exception):
            (args.out / "failed.png").write_bytes(machine.screen.png())
            for name in ("app.log", "node.log"):
                tail = (machine.work / name).read_bytes()[-20000:]
                (args.out / name).write_bytes(tail)
        raise
    finally:
        machine.close_stage()
    (args.out / f"{args.what}.json").write_text(
        json.dumps(results, ensure_ascii=False, indent=1), encoding="utf-8"
    )


if __name__ == "__main__":
    main()
