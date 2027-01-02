"""What a process used, and what it wrote, on a system without a count of it."""

import collections
import itertools
import os
import threading
import time

from clock import now

# [tasks] holds (name, seconds, wakeups) by thread, where the system says.
Usage = collections.namedtuple(
    "Usage", "at cpu wakeups threads written pss uss rss tasks", defaults=[None]
)


class Tally:
    """Adds up what a process spends between readings. Read often enough, a
    thread that ended in between loses next to nothing."""

    def __init__(self, first):
        self.first = self.last = first
        self.cpu = self.wakeups = 0
        self.by_name = collections.Counter()
        self.woken = collections.Counter()

    def add(self, usage):
        if usage.tasks is None:
            self.cpu += usage.cpu - self.last.cpu
            self.wakeups += usage.wakeups - self.last.wakeups
        else:
            for key, (name, cpu, wakeups) in usage.tasks.items():
                _, cpu_before, wakeups_before = self.last.tasks.get(key, (name, 0, 0))
                self.cpu += cpu - cpu_before
                self.wakeups += wakeups - wakeups_before
                self.by_name[name] += cpu - cpu_before
                self.woken[name] += wakeups - wakeups_before
        self.last = usage

    def result(self):
        last = self.last
        seconds = last.at - self.first.at
        return {
            "cpu": round(self.cpu / seconds * 100, 3),
            "wakeups": round(self.wakeups / seconds, 2),
            "written": last.written - self.first.written,
            "threads": last.threads,
            "pss": last.pss,
            "uss": last.uss,
            "rss": last.rss,
            "by_name": {
                name: round(cpu / seconds * 100, 3)
                for name, cpu in self.by_name.most_common(8)
                if cpu > 0
            },
            "woken": {
                name: round(wakeups / seconds, 2)
                for name, wakeups in self.woken.most_common(8)
                if wakeups > 0
            },
        }


def ended(process, seconds):
    """Waits for the end of [process] and says how long that took, or None."""
    began = now()
    while process.poll() is None:
        if now() - began > seconds:
            return None
        time.sleep(0.002)
    return now() - began


class FolderPoll:
    """Looks at every file of a folder ten times a second. A file written twice
    in between counts once."""

    def __init__(self, folder, also=(), pace=0.1):
        self.folder = str(folder)
        self.also = also
        self.pace = pace
        self.counts = collections.Counter()
        self.seen = self._look()
        self.stopped = threading.Event()
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def _look(self):
        seen = {}
        inside = (
            os.path.join(folder, name)
            for folder, _, names in os.walk(self.folder)
            for name in names
        )
        for path in itertools.chain(inside, self.also):
            try:
                found = os.stat(path)
            except OSError:
                continue
            name = os.path.relpath(path, self.folder)
            if name.startswith(".."):
                name = os.path.basename(path)
            seen[name] = (found.st_mtime_ns, found.st_size)
        return seen

    def _run(self):
        while not self.stopped.wait(self.pace):
            self.read()

    def read(self):
        seen = self._look()
        for path, state in seen.items():
            if self.seen.get(path) != state:
                self.counts[path] += 1
        self.seen = seen

    def close(self):
        self.stopped.set()
        self.thread.join()
        return {f"{path} changed": count for path, count in self.counts.items()}

