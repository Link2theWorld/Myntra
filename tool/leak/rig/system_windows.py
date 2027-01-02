"""The Windows proxy settings and WinINET, the stack that reads them."""
import ctypes
import json
import sys
import time
import winreg
from ctypes import wintypes

KEY = r'Software\Microsoft\Windows\CurrentVersion\Internet Settings'
OPEN_PRECONFIG = 0
RELOAD_NO_CACHE = 0x80000000 | 0x04000000
OPTION_CONNECT_TIMEOUT, OPTION_SETTINGS_CHANGED, OPTION_REFRESH = 2, 39, 37

wininet = ctypes.WinDLL('wininet', use_last_error=True)
advapi = ctypes.WinDLL('advapi32', use_last_error=True)
wininet.InternetOpenW.restype = wintypes.HANDLE
wininet.InternetOpenW.argtypes = [
    wintypes.LPCWSTR, wintypes.DWORD, wintypes.LPCWSTR, wintypes.LPCWSTR, wintypes.DWORD]
wininet.InternetOpenUrlW.restype = wintypes.HANDLE
wininet.InternetOpenUrlW.argtypes = [
    wintypes.HANDLE, wintypes.LPCWSTR, wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p]
wininet.InternetReadFile.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD)]
wininet.InternetCloseHandle.argtypes = [wintypes.HANDLE]
wininet.InternetSetOptionW.argtypes = [wintypes.HANDLE, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD]


def say(value):
    print(json.dumps(value), flush=True)


def value(key, name, default):
    try:
        return winreg.QueryValueEx(key, name)[0]
    except FileNotFoundError:
        return default


def read(key):
    manual, script = value(key, 'ProxyEnable', 0), value(key, 'AutoConfigURL', '')
    server = value(key, 'ProxyServer', '') if manual else ''
    return {'on': bool(manual or script), 'detail': f'{server} {script}'.strip()}


def watch():
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, KEY, 0, winreg.KEY_READ | winreg.KEY_NOTIFY) as key:
        last = read(key)
        say(last)
        while True:
            # Names and values of this key, answered as soon as one is written.
            advapi.RegNotifyChangeKeyValue(wintypes.HKEY(int(key)), True, 0x1 | 0x4, None, False)
            now = read(key)
            if now != last:
                last = now
                say(now)


def fetch(url):
    session = wininet.InternetOpenW('leak-rig', OPEN_PRECONFIG, None, None, 0)
    try:
        timeout = wintypes.DWORD(3000)
        wininet.InternetSetOptionW(
            session, OPTION_CONNECT_TIMEOUT, ctypes.byref(timeout), ctypes.sizeof(timeout))
        page = wininet.InternetOpenUrlW(session, url, None, 0, RELOAD_NO_CACHE, None)
        if not page:
            return None
        try:
            body, size = ctypes.create_string_buffer(256), wintypes.DWORD()
            if not wininet.InternetReadFile(page, body, 256, ctypes.byref(size)):
                return None
            return body.raw[:size.value].decode(errors='replace')
        finally:
            wininet.InternetCloseHandle(page)
    finally:
        wininet.InternetCloseHandle(session)


def ask(url):
    number = 0
    while True:
        number += 1
        say({'answer': fetch(f'{url}{number}')})
        time.sleep(0.1)


def clear():
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, KEY, 0, winreg.KEY_SET_VALUE) as key:
        winreg.SetValueEx(key, 'ProxyEnable', 0, winreg.REG_DWORD, 0)
        try:
            winreg.DeleteValue(key, 'AutoConfigURL')
        except FileNotFoundError:
            pass
    for option in (OPTION_SETTINGS_CHANGED, OPTION_REFRESH):
        wininet.InternetSetOptionW(None, option, None, 0)


{'watch': watch, 'clear': clear, 'ask': lambda: ask(sys.argv[2])}[sys.argv[1]]()
