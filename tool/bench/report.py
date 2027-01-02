"""Turns the results of a run into tables.

The noise is how far apart two groups of one build came out. A difference
counts only past 5% and past twice the noise; README.md has the rule.
"""

import collections
import json
import pathlib

from stats import apart, median, percentile, verdict

WORDS = {"slower": "slower", "faster": "faster", "same": "no difference", "unknown": "–"}


def table(head, rows):
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    lines += ["| " + " | ".join(map(str, row)) + " |" for row in rows]
    return "\n".join(lines) + "\n"


def number(value, digits=0):
    return "–" if value is None else f"{value:,.{digits}f}"


def share(value):
    return "–" if value is None else f"{value * 100:.1f}%"


def compare(what, groups, digits=0):
    """One row: each build's two medians, the noise and the change.

    [groups] maps a build to its groups, each a list of numbers.
    """
    old, new = list(groups)
    noises = [
        apart(first, second)
        for first, second, *_ in (group for group in groups.values() if len(group) > 1)
        if first and second
    ]
    noise = max((value for value in noises if value is not None), default=None)
    sides = {name: [x for group in found for x in group] for name, found in groups.items()}
    cells = [
        f"{number(median(sides[name]), digits)} "
        f"({' / '.join(number(median(group), digits) for group in groups[name])})"
        for name in (old, new)
    ]
    change = verdict(sides[old], sides[new], noise)
    return [
        what,
        *cells,
        share(noise),
        "–" if change is None else f"{change[0] * 100:+.1f}%",
        "–" if change is None else WORDS[change[1]],
    ]


def grouped(rows, key, builds):
    groups = {}
    for name in builds:
        mine = [row for row in rows if row["build"] == name]
        groups[name] = [
            [key(row) for row in mine if row["group"] == group and key(row) is not None]
            for group in sorted({row["group"] for row in mine})
        ]
    return groups


def builds_of(rows):
    return list(dict.fromkeys(row["build"] for row in rows))


def alternating(rows):
    """Every other run of a build is its second group, so that a machine that
    slows down with the hours slows both groups."""
    seen = collections.Counter()
    for row in rows:
        key = (row["build"], row["profiles"], row["cold"])
        row["group"] = seen[key] % 2
        seen[key] += 1
    return rows


def boot(rows):
    rows = alternating(rows)
    builds = builds_of(rows)
    found = []
    for profiles, cold in sorted({(r["profiles"], not r["cold"]) for r in rows}):
        mine = [r for r in rows if r["profiles"] == profiles and r["cold"] == (not cold)]
        for key, what in [
            ("window", "window"),
            ("content", "first screen"),
            ("connected", "first request through the line"),
            ("full", "nothing left to draw"),
            ("quit", "quit"),
        ]:
            name = f"{what}, {profiles} subscription(s), {'warm' if cold else 'cold'}"
            found.append(compare(name, grouped(mine, lambda r: r[key], builds)))
    return table(["ms", *builds, "noise", "change", "verdict"], found)


def idle(rows):
    builds = builds_of(rows)
    found = []
    for hidden, traffic in sorted({(r["hidden"], r["traffic"]) for r in rows}):
        mine = [
            {**r, "group": r.get("group", r["turn"])}
            for r in rows
            if r["hidden"] == hidden and r["traffic"] == traffic
        ]
        where = ("hidden" if hidden else "shown") + (", with traffic" if traffic else "")
        ten = 600

        def writes(row):
            total = sum(
                count
                for name, count in row["files"].items()
                if name.startswith(("shared_preferences.json ", "io.github."))
                and name.endswith(("moved in", "changed"))
            )
            return total * ten / row["seconds"]

        def every(row):
            total = sum(
                count
                for name, count in row["files"].items()
                if name.endswith(("moved in", "changed", "modified"))
            )
            return total * ten / row["seconds"]

        def undrawn(row):
            """Without the threads that do a graphics card's work."""
            names = row["app"].get("by_name")
            if not names:
                return None
            drawing = sum(
                share
                for name, share in names.items()
                if name.startswith(("llvmpipe", "io.flutter.rast"))
            )
            return row["app"]["cpu"] - drawing

        for what, key, digits in [
            ("settings file rewritten in ten minutes", writes, 1),
            ("all file writes in ten minutes", every, 1),
            ("app: % of one core", lambda r: r["app"]["cpu"], 2),
            ("app but for drawing: % of one core", undrawn, 2),
            ("app: wakeups a second", lambda r: r["app"]["wakeups"], 1),
            ("app: memory, MB", lambda r: r["app"]["pss"] / 1024, 1),
            ("app: KB to disk", lambda r: r["app"]["written"] / 1024, 0),
            ("Core: % of one core", lambda r: r.get("core", {}).get("cpu"), 2),
            ("Core: wakeups a second", lambda r: r.get("core", {}).get("wakeups"), 1),
            (
                "Core: memory, MB",
                lambda r: r["core"]["pss"] / 1024 if "core" in r else None,
                1,
            ),
        ]:
            found.append(compare(f"{what}, {where}", grouped(mine, key, builds), digits))
    return table(["connected, untouched", *builds, "noise", "change", "verdict"], found)


def frame_costs(frames, period=1000 / 60):
    """What the frames of a scene cost, in milliseconds, and how many the
    screen waited for in vain."""
    build = [frame[2] / 1000 for frame in frames]
    raster = [frame[3] / 1000 for frame in frames]
    missed = 0
    for before, after in zip(frames, frames[1:]):
        gap = (after[0] - before[0]) / 1000
        if gap < 250:
            missed += max(0, round(gap / period) - 1)
    return {
        "frames": len(frames),
        "build50": median(build),
        "build99": percentile(build, 0.99),
        "raster50": median(raster),
        "raster99": percentile(raster, 0.99),
        "missed": missed / (len(frames) + missed) if frames else None,
    }


def ui(rows):
    builds = builds_of(rows)
    found = []
    for scene in dict.fromkeys(row["scene"] for row in rows):
        mine = [
            {**row, **frame_costs(row["frames"])} for row in rows if row["scene"] == scene
        ]
        for key, what, digits in [
            ("frames", "frames", 0),
            ("build50", "build, middle", 2),
            ("build99", "build, slowest 1%", 2),
            ("raster50", "draw, middle", 2),
            ("raster99", "draw, slowest 1%", 2),
        ]:
            found.append(
                compare(f"{scene}: {what}", grouped(mine, lambda r: r[key], builds), digits)
            )
        groups = grouped(mine, lambda r: r["missed"], builds)
        found.append(
            [
                f"{scene}: frames missed",
                *(
                    f"{share(median([x for g in groups[name] for x in g]))} "
                    f"({' / '.join(share(median(g)) for g in groups[name])})"
                    for name in builds
                ),
                "",
                "",
                "",
            ]
        )
    return table(["ms", *builds, "noise", "change", "verdict"], found)


def calls(rows):
    builds = builds_of(rows)
    found = []
    for action in dict.fromkeys(row["action"] for row in rows):
        mine = {
            row["build"]: row for row in rows if row["action"] == action
        }
        for kind, what in [
            ("asked", "asks the Core"),
            ("told", "hears from the Core"),
            ("files", "writes"),
            ("frames", "frames"),
            ("rebuilds", "builds again"),
        ]:
            if kind != "frames" and not any(row.get(kind) for row in mine.values()):
                continue
            cells = []
            for name in builds:
                row = mine.get(name, {})
                counts = row.get(kind) or {}
                if kind == "frames":
                    cells.append(str(counts or 0))
                    continue
                if kind == "rebuilds":
                    counts = {"all": sum(counts.values()), **counts}
                top = sorted(counts.items(), key=lambda item: -item[1])[:12]
                cells.append(
                    "<br>".join(f"{key} ×{count}" for key, count in top) or "nothing"
                )
            times = next(iter(mine.values()))["times"]
            found.append([f"{action} (×{times}): {what}", *cells])
    return table(["in all", *builds], found)


def write(folder):
    parts = []
    for path in sorted(pathlib.Path(folder).rglob("*.json")):
        kind = {"boot": boot, "idle": idle, "ui": ui, "calls": calls}.get(path.stem)
        if kind:
            rows = json.loads(path.read_text(encoding="utf-8"))
            about = path.with_name("machine.json")
            words = json.loads(about.read_text()).values() if about.exists() else []
            head = f"## {path.parent.name}\n\n{', '.join(map(str, words))}"
            parts.append(f"{head}\n\n{kind(rows)}")
    return "\n".join(parts)
