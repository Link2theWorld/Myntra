"""Watches the X server's frame buffer, which Xvfb keeps in a file."""

import array
import itertools
import mmap
import operator
import struct
import zlib

from clock import now

STEP = 4


class Screen:
    def __init__(self, path):
        with open(path, "rb") as file:
            self.memory = mmap.mmap(file.fileno(), 0, prot=mmap.PROT_READ)
        order = ">" if self.memory[0] == 0 else "<"
        head = struct.unpack(order + "25I", self.memory[:100])
        self.width, self.height = head[4], head[5]
        self.stride = head[12]
        self.pixels = head[0] + head[19] * 12

    def sample(self):
        rows = []
        for y in range(0, self.height, STEP):
            start = self.pixels + y * self.stride
            row = array.array("I", self.memory[start : start + self.width * 4])
            rows.append(row[::STEP].tobytes())
        return b"".join(rows)

    def png(self, sample=None):
        """The whole screen, or one sample of it a quarter as large."""
        if sample is not None:
            return picture(
                sample,
                (self.width + STEP - 1) // STEP,
                (self.height + STEP - 1) // STEP,
            )
        rows = []
        for y in range(self.height):
            start = self.pixels + y * self.stride
            rows.append(self.memory[start : start + self.width * 4])
        return picture(b"".join(rows), self.width, self.height)


def picture(data, width, height):
    """A PNG of pixels that hold blue, green, red and nothing."""
    rgb = bytearray(width * height * 3)
    rgb[0::3], rgb[1::3], rgb[2::3] = data[2::4], data[1::4], data[0::4]
    raw = b"".join(
        b"\0" + bytes(rgb[y * width * 3 : (y + 1) * width * 3]) for y in range(height)
    )

    def chunk(kind, body):
        return (
            struct.pack(">I", len(body))
            + kind
            + body
            + struct.pack(">I", zlib.crc32(kind + body))
        )

    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 6))
        + chunk(b"IEND", b"")
    )


def differing(a, b):
    """The share of samples that are not the same."""
    first = memoryview(a).cast("I")
    second = memoryview(b).cast("I")
    return sum(map(operator.ne, first, second)) / len(first)


def detail(sample, within):
    """How many samples do not look like the one before them. A plain window
    has next to none, and every letter and picture adds some."""
    pixels = memoryview(sample).cast("I")
    return sum(itertools.compress(map(operator.ne, pixels, pixels[1:]), within))


class Film:
    """Every change the screen went through, each with its time."""

    def __init__(self, screen):
        self.screen = screen
        self.before = screen.sample()
        self.frames = []
        self._last = self.before

    def look(self):
        at = now()
        sample = self.screen.sample()
        if sample != self._last:
            self._last = sample
            self.frames.append((at, sample))

    def moments(self, tell=False):
        """The window, the first screen and the last of its changes.

        The window is there once 2% of the screen changed. The first screen is
        there once it holds half the detail of the last picture, and the look is
        whole once only 3% of it is still to change. Asked to [tell], it keeps
        the numbers of every change.
        """
        found = {"window": None, "content": None, "full": None}
        self.story = []
        if not self.frames:
            return found
        final = self.frames[-1][1]
        before = memoryview(self.before).cast("I")
        window = list(map(operator.ne, before, memoryview(final).cast("I")))
        whole = detail(final, window) or 1
        for at, sample in self.frames:
            shown = None
            if tell or found["content"] is None:
                shown = detail(sample, window) / whole
            if found["window"] is None and differing(self.before, sample) > 0.02:
                found["window"] = at
            if found["content"] is None and found["window"] and shown >= 0.5:
                found["content"] = at
            if tell:
                self.story.append((at, shown, differing(sample, final)))
        for at, sample in reversed(self.frames):
            if differing(sample, final) > 0.03:
                break
            found["full"] = at
        return found

    def picture(self, sample):
        return self.screen.png(sample)

    def picture_at(self, moment):
        for at, sample in self.frames:
            if at == moment:
                return self.picture(sample)
        return None
