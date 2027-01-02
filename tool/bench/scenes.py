"""What the bench does inside the app, and what it counts meanwhile.

Each step finds what it presses by the words on it or by its name for a screen
reader, so the scenes outlive a new layout as long as the words stay.
"""

import concurrent.futures
import http.client
import json
import time

import seed
from bench import RECORD, Knocks, hand_on, prepare, restore, say

BESIDE = {"do": "tapAt", "x": 250, "y": 110}


def tap(text, **more):
    return {"do": "tap", "text": text, **more}


def named(name, **more):
    return {"do": "tap", "name": name, "whole": False, **more}


def scroll(seconds, **more):
    return {"do": "scroll", "seconds": seconds, **more}


BACK = {"do": "back"}
# A scene: how to get there, then what is measured, each step with the seconds
# it is given to come to rest.
SCENES = {
    "switch tabs": (
        [tap("首页")],
        [(tap("服务器"), 1), (tap("设置"), 1), (tap("首页"), 1)],
    ),
    "push a page": (
        [tap("设置")],
        [(tap("常规"), 1.2), (BACK, 1.2), (tap("主题"), 1.2), (BACK, 1.2)],
    ),
    "open a panel": ([tap("设置")], [(tap("日志"), 1.5), (BACK, 1.2)]),
    "open a menu": (
        [tap("首页")],
        [(named(seed.server_name(1), right=True), 1), (BESIDE, 1)],
    ),
    "scroll the servers": (
        [tap("首页"), scroll(0.5, to="start")],
        [(scroll(5), 0.5)],
    ),
    "scroll the log": (
        [scroll(0.5, to="start"), tap("设置"), tap("日志")],
        [(scroll(5), 0.5)],
    ),
    "scroll the records": (
        [BACK, tap("流量"), tap("联网记录")],
        [(scroll(5), 0.5)],
    ),
    "home, left alone": ([BACK, tap("首页")], [(None, 10)]),
    "settings, left alone": ([tap("设置")], [(None, 10)]),
}


def flood(count, tag, port=RECORD[1]):
    """[count] connections through the line, each a record and, as far as the
    Core says so, a log line."""

    def one(index):
        line = http.client.HTTPConnection(RECORD[0], port, timeout=10)
        try:
            line.request("GET", f"/{tag}/{index}")
            return line.getresponse().status < 300
        except (OSError, http.client.HTTPException):
            return False
        finally:
            line.close()

    with concurrent.futures.ThreadPoolExecutor(24) as pool:
        return sum(pool.map(one, range(count)))


def is_short(hand):
    """A Core that keeps no such log leaves the page all but empty."""
    lists = hand.ask(do="lists")
    return not lists or lists[0][0] < 2000


def frames_of(hand, steps):
    """The frames between the first step and the end of the last rest."""
    hand.ask(do="frames", on=True)
    began = hand.ask(do="clock")
    answers = []
    for step, rest in steps:
        if step:
            answers.append(hand.ask(**step))
        time.sleep(rest)
    ended = hand.ask(do="clock")
    frames = hand.ask(do="frames", on=False)
    return [f for f in frames if began <= f[0] <= ended], answers


def ui(machine, builds, args):
    """Every scene [turns] times in one run of the app, the builds in turn."""
    results = []
    settings = {
        "patch": {"log-level": "info"},
        "recordsUsage": True,
        "protectionPaused": args.unguarded,
    }
    for name, build in builds.items():
        machine.use(build)
        prepare(machine, f"{name}-ui", [args.servers], **settings)
    for group in range(args.groups):
        for name, build in builds.items():
            machine.use(build)
            restore(machine, f"{name}-ui")
            hand = hand_on(machine, f"{name}-ui")
            hand.ask(**tap("设置"))
            say(name, "flooded", flood(args.lines, f"flood-{group}"))
            time.sleep(3)
            for turn in range(args.turns):
                for scene, (way, steps) in SCENES.items():
                    for step in way:
                        hand.ask(**step)
                        time.sleep(0.8)
                    if scene.startswith("scroll") and is_short(hand):
                        say(name, scene, "has nothing to scroll")
                        continue
                    frames, answers = frames_of(hand, steps)
                    results.append(
                        {
                            "build": name,
                            "core": machine.core,
                            "group": group,
                            "turn": turn,
                            "scene": scene,
                            "frames": frames,
                            "answers": answers,
                        }
                    )
                    if group == 0 and turn == 0:
                        picture = f"ui-{name}-{scene.replace(' ', '-')}.png"
                        (args.out / picture).write_bytes(machine.screen.png())
                    say(name, group, turn, scene, len(frames), answers)
                hand.ask(**tap("首页"))
            if not machine.close_window():
                raise RuntimeError("the window did not go")
            time.sleep(5)
            frames, _ = frames_of(hand, [(None, 60)])
            results.append(
                {
                    "build": name,
                    "group": group,
                    "turn": 0,
                    "scene": "hidden for a minute",
                    "frames": frames,
                }
            )
            say(name, group, "hidden", len(frames))
            machine.stop()
            (args.out / "ui.json").write_text(json.dumps(results))
    return results


def calls(machine, builds, args):
    """What each action asks of the Core, writes to disk and builds again."""
    results = []
    quiet = {"patch": {"log-level": "error"}}
    loud = {"patch": {"log-level": "info"}}
    for name, build in builds.items():
        machine.use(build)
        for kind, settings in [("calls", quiet), ("loud", loud)]:
            key = f"{name}-{kind}"
            prepare(machine, key, [args.servers], **settings)
            restore(machine, key)
            hand = hand_on(machine, key)
            actions = quiet_actions(machine) if kind == "calls" else LOUD
            for action, (way, steps, times) in actions.items():
                for step in way:
                    press(hand, step)
                    time.sleep(1.5)
                result = count(machine, hand, key, steps, args.rebuilds)
                result |= {"core": machine.core, "build": name, "action": action, "times": times}
                results.append(result)
                say(name, json.dumps(result, ensure_ascii=False))
                picture = f"calls-{name}-{len(results):02d}.png"
                (args.out / picture).write_bytes(machine.screen.png())
                (args.out / "calls.json").write_text(
                    json.dumps(results, ensure_ascii=False), encoding="utf-8"
                )
            machine.stop()
    return results


def quiet_actions(machine):
    def traffic(seconds):
        def run():
            knocks = Knocks("idle", pace=1)
            time.sleep(seconds)
            knocks.stop()

        return run

    return {
        "choose a server": (
            [tap("首页")],
            [(named(seed.server_name(index)), 3) for index in (1, 2, 3, 4, 0)],
            5,
        ),
        "choose a mode": (
            [],
            [(named(mode), 3) for mode in ("国内直连", "全局") * 2],
            4,
        ),
        "move the window": ([], [(machine.drag_window, 3)] * 3, 3),
        "home for a minute": ([], [(None, 60)], 1),
        "home for a minute, a request a second": ([], [(traffic(60), 0)], 1),
        "flip a switch of the window alone": (
            [tap("设置"), tap("常规")],
            [(tap("退出时最小化"), 3)] * 4,
            4,
        ),
        "settings for a minute": ([BACK], [(None, 60)], 1),
        "hidden for a minute": (
            [tap("首页"), machine.close_window],
            [(None, 60)],
            1,
        ),
        "hidden for a minute, a request a second": ([], [(traffic(60), 0)], 1),
    }


LOUD = {
    "1,000 connections, the log on the screen": (
        [tap("设置"), tap("日志")],
        [(lambda: flood(1000, "log"), 3)],
        1,
    ),
    "1,000 connections, home on the screen": (
        [BACK, tap("首页")],
        [(lambda: flood(1000, "home"), 3)],
        1,
    ),
}


def press(hand, step):
    return step() if callable(step) else hand.ask(**step)


def count(machine, hand, key, steps, rebuilds):
    """Runs [steps] under the tracer or, in a debug build, under the count of
    what Flutter builds again."""
    watch = machine.watch_files(machine.home(key))
    trace = None if rebuilds else machine.trace()
    if rebuilds:
        hand.ask(do="rebuilds", on=True)
    hand.ask(do="frames", on=True)
    watch.read()
    watch.counts.clear()
    began = time.time()
    answers = []
    pressed = []
    for step, rest in steps:
        answers.append(press(hand, step) if step else None)
        pressed.append(time.time())
        time.sleep(rest)
    ended = time.time()
    files = watch.close()
    result = {
        "seconds": round(ended - began, 1),
        "answers": answers,
        "frames": len(hand.ask(do="frames", on=False)),
        "files": files,
    }
    if rebuilds:
        result["rebuilds"] = hand.ask(do="rebuilds", on=False)
    else:
        path = trace.close()
        read = trace.read(path, began, ended)
        result["pressed"] = pressed
        result["talk"] = trace.talk(path, began, ended)
        result["heard"] = trace.heard(path)
        result["asked"], result["told"] = read["asked"], read["told"]
        result["calls"] = read["files"]
    return result
