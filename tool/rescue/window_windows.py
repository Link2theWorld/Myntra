"""A console window of its own, typed into and read as a person would."""

import ctypes as c
import re
import time
from ctypes import wintypes as w

kernel = c.WinDLL('kernel32', use_last_error=True)
security = c.WinDLL('advapi32', use_last_error=True)
user = c.WinDLL('user32', use_last_error=True)

NEW_CONSOLE = 0x10
RED = (4, 12)
PROMPT = re.compile(r'^(?:PS )?[A-Za-z]:\\[^<>|]*> ?$')
QUIET = 1.2


class Coord(c.Structure):
    _fields_ = [('x', w.SHORT), ('y', w.SHORT)]


class Rect(c.Structure):
    _fields_ = [(side, w.SHORT) for side in ('left', 'top', 'right', 'bottom')]


class Screen(c.Structure):
    _fields_ = [
        ('size', Coord),
        ('cursor', Coord),
        ('attributes', w.WORD),
        ('window', Rect),
        ('largest', Coord),
    ]


class Key(c.Structure):
    _fields_ = [
        ('down', w.BOOL),
        ('repeat', w.WORD),
        ('code', w.WORD),
        ('scan', w.WORD),
        ('char', w.WCHAR),
        ('state', w.DWORD),
    ]


class Record(c.Structure):
    _fields_ = [('type', w.WORD), ('key', Key)]


class Startup(c.Structure):
    _fields_ = [
        ('cb', w.DWORD),
        ('reserved', w.LPWSTR),
        ('desktop', w.LPWSTR),
        ('title', w.LPWSTR),
        ('x', w.DWORD),
        ('y', w.DWORD),
        ('width', w.DWORD),
        ('height', w.DWORD),
        ('columns', w.DWORD),
        ('rows', w.DWORD),
        ('fill', w.DWORD),
        ('flags', w.DWORD),
        ('show', w.WORD),
        ('extra', w.WORD),
        ('extra_data', c.c_void_p),
        ('stdin', w.HANDLE),
        ('stdout', w.HANDLE),
        ('stderr', w.HANDLE),
    ]


class Process(c.Structure):
    _fields_ = [
        ('process', w.HANDLE),
        ('thread', w.HANDLE),
        ('pid', w.DWORD),
        ('tid', w.DWORD),
    ]


class Label(c.Structure):
    _fields_ = [('sid', c.c_void_p), ('attributes', w.DWORD)]


def _declare(function, result, *arguments):
    function.restype = result
    function.argtypes = arguments


_declare(kernel.AttachConsole, w.BOOL, w.DWORD)
_declare(kernel.FreeConsole, w.BOOL)
_declare(kernel.CloseHandle, w.BOOL, w.HANDLE)
_declare(
    kernel.CreateFileW,
    w.HANDLE,
    *(w.LPCWSTR, w.DWORD, w.DWORD, c.c_void_p, w.DWORD, w.DWORD, w.HANDLE),
)
_declare(kernel.TerminateProcess, w.BOOL, w.HANDLE, w.UINT)
_declare(kernel.WaitForSingleObject, w.DWORD, w.HANDLE, w.DWORD)
_declare(
    kernel.CreateProcessW,
    w.BOOL,
    *(w.LPCWSTR, w.LPWSTR, c.c_void_p, c.c_void_p, w.BOOL, w.DWORD),
    *(c.c_void_p, w.LPCWSTR, c.POINTER(Startup), c.POINTER(Process)),
)
_declare(
    security.CreateProcessAsUserW,
    w.BOOL,
    *(w.HANDLE, w.LPCWSTR, w.LPWSTR, c.c_void_p, c.c_void_p, w.BOOL, w.DWORD),
    *(c.c_void_p, w.LPCWSTR, c.POINTER(Startup), c.POINTER(Process)),
)
_declare(kernel.GetConsoleScreenBufferInfo, w.BOOL, w.HANDLE, c.POINTER(Screen))
_declare(
    kernel.ReadConsoleOutputCharacterW,
    w.BOOL,
    *(w.HANDLE, w.LPWSTR, w.DWORD, Coord, c.POINTER(w.DWORD)),
)
_declare(
    kernel.ReadConsoleOutputAttribute,
    w.BOOL,
    *(w.HANDLE, c.POINTER(w.WORD), w.DWORD, Coord, c.POINTER(w.DWORD)),
)
_declare(
    kernel.WriteConsoleInputW,
    w.BOOL,
    *(w.HANDLE, c.POINTER(Record), w.DWORD, c.POINTER(w.DWORD)),
)
_declare(user.VkKeyScanW, w.SHORT, w.WCHAR)
_declare(user.MapVirtualKeyW, w.UINT, w.UINT, w.UINT)
_declare(
    security.SaferCreateLevel,
    w.BOOL,
    *(w.DWORD, w.DWORD, w.DWORD, c.POINTER(w.HANDLE), c.c_void_p),
)
_declare(
    security.SaferComputeTokenFromLevel,
    w.BOOL,
    *(w.HANDLE, w.HANDLE, c.POINTER(w.HANDLE), w.DWORD, c.c_void_p),
)
_declare(security.ConvertStringSidToSidW, w.BOOL, w.LPCWSTR, c.POINTER(c.c_void_p))
_declare(security.GetLengthSid, w.DWORD, c.c_void_p)
_declare(
    security.SetTokenInformation, w.BOOL, w.HANDLE, c.c_int, c.c_void_p, w.DWORD
)


def _check(passed):
    if not passed:
        raise c.WinError(c.get_last_error())


def _ordinary_token():
    """What a window opened without "as administrator" runs with."""
    level, token, sid = w.HANDLE(), w.HANDLE(), c.c_void_p()
    _check(security.SaferCreateLevel(2, 0x20000, 1, c.byref(level), None))
    _check(security.SaferComputeTokenFromLevel(level, None, c.byref(token), 0, None))
    _check(security.ConvertStringSidToSidW('S-1-16-8192', c.byref(sid)))
    label = Label(sid, 0x20)
    size = c.sizeof(label) + security.GetLengthSid(sid)
    _check(security.SetTokenInformation(token, 25, c.byref(label), size))
    return token


def _records(text):
    keys = []
    for char in text:
        scan = user.VkKeyScanW('\r' if char == '\n' else char)
        code = scan & 0xFF if scan != -1 else 0
        state = 0x10 if scan != -1 and scan >> 8 & 1 else 0
        for down in (1, 0):
            key = Key(
                *(down, 1, code, user.MapVirtualKeyW(code, 0)),
                *('\r' if char == '\n' else char, state),
            )
            keys.append(Record(1, key))
    return keys


class Window:
    def __init__(self, program, ordinary=False, folder='C:\\'):
        startup, self.process = Startup(), Process()
        startup.cb = c.sizeof(startup)
        line = c.create_unicode_buffer(program)
        rest = (None, None, False, NEW_CONSOLE, None, folder)
        ends = (c.byref(startup), c.byref(self.process))
        if ordinary:
            token = _ordinary_token()
            _check(security.CreateProcessAsUserW(token, None, line, *rest, *ends))
        else:
            _check(kernel.CreateProcessW(None, line, *rest, *ends))
        kernel.FreeConsole()
        for attempt in range(100):
            if kernel.AttachConsole(self.process.pid):
                break
            time.sleep(0.1)
        else:
            raise c.WinError(c.get_last_error())
        self.input = self._open('CONIN$')
        self.output = self._open('CONOUT$')
        self.greeting = self._settle(0, 60)

    def _open(self, name):
        handle = kernel.CreateFileW(name, 0xC0000000, 3, None, 3, 0, None)
        if handle in (None, w.HANDLE(-1).value):
            raise c.WinError(c.get_last_error())
        return handle

    def _info(self):
        info = Screen()
        _check(kernel.GetConsoleScreenBufferInfo(self.output, c.byref(info)))
        return info

    def _rows(self, first):
        info = self._info()
        width = info.size.x
        rows = []
        for y in range(first, info.cursor.y + 1):
            text = c.create_unicode_buffer(width + 1)
            colours = (w.WORD * width)()
            count = w.DWORD()
            at = Coord(0, y)
            kernel.ReadConsoleOutputCharacterW(
                self.output, text, width, at, c.byref(count)
            )
            kernel.ReadConsoleOutputAttribute(
                self.output, colours, width, at, c.byref(count)
            )
            line = text[:width].replace('\0', ' ')
            red = any(
                char.strip() and colour & 0xF in RED
                for char, colour in zip(line, colours)
            )
            rows.append((line.rstrip(), red))
        return rows

    def _settle(self, first, seconds, ending=None):
        deadline = time.monotonic() + seconds
        before, since = None, time.monotonic()
        rows = []
        while time.monotonic() < deadline:
            time.sleep(0.2)
            rows = self._rows(first)
            if rows != before:
                before, since = rows, time.monotonic()
                continue
            shown = [line for line, _ in rows if line]
            ready = shown and (
                PROMPT.match(shown[-1]) or ending and ending in shown[-1]
            )
            if ready and time.monotonic() - since > QUIET:
                break
        return rows

    def run(self, text, seconds=120, ending=None):
        """The rows after the pasted line, and whether any of them is red."""
        info = self._info()
        first, width, column = info.cursor.y, info.size.x, info.cursor.x
        records = _records(text)
        for start in range(0, len(records), 64):
            part = records[start : start + 64]
            count = w.DWORD()
            _check(
                kernel.WriteConsoleInputW(
                    self.input, (Record * len(part))(*part), len(part), c.byref(count)
                )
            )
            time.sleep(0.02)
        time.sleep(1.0)
        enter = _records('\n')
        count = w.DWORD()
        _check(
            kernel.WriteConsoleInputW(
                self.input, (Record * len(enter))(*enter), len(enter), c.byref(count)
            )
        )
        echo = (column + len(text)) // width + 1
        rows = self._settle(first + 1, seconds, ending)[echo - 1 :]
        body = [(line, red) for line, red in rows if line.strip()]
        if body and PROMPT.match(body[-1][0]):
            body.pop()
        return [line for line, _ in body], any(red for _, red in body)

    def close(self):
        kernel.TerminateProcess(self.process.process, 0)
        kernel.WaitForSingleObject(self.process.process, 5000)
        for handle in (self.input, self.output):
            kernel.CloseHandle(handle)
        kernel.FreeConsole()
        for handle in (self.process.process, self.process.thread):
            kernel.CloseHandle(handle)
