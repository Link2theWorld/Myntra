"""What a process used, and what it wrote, on a system without a count of it."""

import collections
import os
import threading

Usage = collections.namedtuple("Usage", "at cpu wakeups threads written pss uss rss")


class FolderPoll:
    """Looks at every file of a folder ten times a second. A file written twice
    in between counts once."""

    def __init__(self, folder, pace=0.1):
        self.folder = str(folder)
        self.pace = pace
        self.counts = collections.Counter()
        self.seen = self._look()
        self.stopped = threading.Event()
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def _look(self):
        seen = {}
        for folder, _, names in os.walk(self.folder):
            for name in names:
                path = os.path.join(folder, name)
                try:
                    found = os.stat(path)
                except OSError:
                    continue
                seen[os.path.relpath(path, self.folder)] = (
                    found.st_mtime_ns,
                    found.st_size,
                )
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

