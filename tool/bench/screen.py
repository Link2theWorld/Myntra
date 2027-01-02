"""Watches the X server's frame buffer, which Xvfb keeps in a file."""

import array
import mmap
import struct
import time
import zlib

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
        if sample is None:
            width, height = self.width, self.height
            data = b"".join(
                self.memory[
                    self.pixels
                    + y * self.stride : self.pixels
                    + y * self.stride
                    + width * 4
                ]
                for y in range(height)
            )
        else:
            width = (self.width + STEP - 1) // STEP
            height = (self.height + STEP - 1) // STEP
            data = sample
        rgb = bytearray(width * height * 3)
        rgb[0::3], rgb[1::3], rgb[2::3] = data[2::4], data[1::4], data[0::4]
        raw = b"".join(
            b"\0" + bytes(rgb[y * width * 3 : (y + 1) * width * 3])
            for y in range(height)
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
    return sum(x != y for x, y in zip(first, second)) / len(first)


class Film:
    """Every change the screen went through, each with its time."""

    def __init__(self, screen):
        self.screen = screen
        self.before = screen.sample()
        self.frames = []
        self._last = self.before

    def look(self):
        now = time.monotonic()
        sample = self.screen.sample()
        if sample != self._last:
            self._last = sample
            self.frames.append((now, sample))

    def moments(self):
        """The window, its first content and the first look that stayed.

        A window alone is one flat color. Content is a dozen colors inside what
        changed. The look stayed from the first frame that is within 3% of the
        last one and never leaves that again.
        """
        window = content = None
        colors_before = len(set(memoryview(self.before).cast("I")))
        for at, sample in self.frames:
            if window is None and differing(self.before, sample) > 0.02:
                window = at
            if window is not None:
                if len(set(memoryview(sample).cast("I"))) >= colors_before + 12:
                    content = at
                    break
        full = None
        if self.frames:
            final = self.frames[-1][1]
            for at, sample in reversed(self.frames):
                if differing(sample, final) > 0.03:
                    break
                full = at
        return {"window": window, "content": content, "full": full}

    def picture_at(self, moment):
        for at, sample in self.frames:
            if at == moment:
                return self.screen.png(sample)
        return None
