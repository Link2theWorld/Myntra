"""Lets the rig refuse what only a phone in trouble refuses.

    python hooks.py <checkout>

The system turning a TUN down and the Core turning a descriptor down cannot be
had from outside, so the built app asks for a file of the rig's first. The
same two calls are hooked in every version.
"""
import pathlib
import sys

FOLDER = pathlib.Path(sys.argv[1]) / 'android/service/src/main/java/com/follow/clash/service'
CALLS = {
    'Core.startTun(': 'takesTun(filesDir, fd) && Core.startTun(',
    'establish()?.detachFd()': 'also { allowTun(filesDir) }.establish()?.detachFd()',
    'build(options).establish()': 'build(options).also { allowTun(filesDir) }.establish()',
}
HOOKS = '''package com.follow.clash.service

import android.os.ParcelFileDescriptor
import java.io.File

internal fun allowTun(folder: File) = check(!File(folder, "refuse-establish").exists()) { "refused by the rig" }

internal fun takesTun(folder: File, fd: Int): Boolean {
    if (!File(folder, "refuse-tun").exists()) return true
    ParcelFileDescriptor.adoptFd(fd).close()
    return false
}
'''


def main():
    file = FOLDER / 'VpnService.kt'
    text = file.read_text()
    replaced = 0
    for call, hooked in CALLS.items():
        if call in text:
            text = text.replace(call, hooked, 1)
            replaced += 1
    if replaced != 2:
        sys.exit(f'{file} makes other calls by now')
    file.write_text(text)
    (FOLDER / 'RigHooks.kt').write_text(HOOKS)


if __name__ == '__main__':
    main()
