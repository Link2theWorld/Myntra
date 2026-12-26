import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'machine.dart';
import 'probe.dart';

/// Tells a busy machine from a run that is down: what takes the processor, how
/// late this program's own timers come, and how long another program waits for
/// a page through the run and for the server itself.
const _load = r'''
import ctypes, os, socket, struct, sys, threading, time
port = int(sys.argv[1])
t0 = time.monotonic()
now = lambda: int((time.monotonic() - t0) * 1000)
lock = threading.Lock()
def say(text):
    with lock:
        print(text, flush=True)
say('SYNC')
def get(host, port, kind):
    sent = now()
    try:
        s = socket.create_connection((host, port), 2)
        up = now()
        s.settimeout(4)
        s.sendall(b'GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')
        while s.recv(4096):
            pass
        s.close()
        if now() - sent > 300:
            say(f'SLOW {kind} sent {sent} up +{up - sent} done +{now() - sent}')
    except OSError as error:
        say(f'LOST {kind} sent {sent} after +{now() - sent} {type(error).__name__}')
def beat(host, port, kind):
    while True:
        threading.Thread(target=get, args=(host, port, kind), daemon=True).start()
        time.sleep(0.25)
threading.Thread(target=beat, args=('1.1.1.1', 80, 'web'), daemon=True).start()
threading.Thread(target=beat, args=('127.0.0.1', port, 'node'), daemon=True).start()
ntdll, k32, psapi = ctypes.windll.ntdll, ctypes.windll.kernel32, ctypes.windll.psapi
H, V, D = ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ulong
k32.OpenProcess.restype = k32.OpenThread.restype = H
k32.OpenProcess.argtypes = k32.OpenThread.argtypes = [D, ctypes.c_int, D]
k32.CloseHandle.argtypes = [H]
k32.GetThreadDescription.argtypes = [H, ctypes.POINTER(ctypes.c_wchar_p)]
ntdll.NtQueryInformationThread.argtypes = [H, ctypes.c_int, V, D, V]
psapi.EnumProcessModules.argtypes = [H, V, D, ctypes.POINTER(D)]
psapi.GetModuleInformation.argtypes = [H, H, V, D]
psapi.GetModuleBaseNameW.argtypes = [H, H, ctypes.c_wchar_p, D]
def modules(pid):
    process = k32.OpenProcess(0x410, 0, pid)
    if not process:
        return []
    many, need = (H * 1024)(), D()
    psapi.EnumProcessModules(process, many, ctypes.sizeof(many), ctypes.byref(need))
    found = []
    for module in many[:need.value // 8]:
        info, name = (ctypes.c_uint64 * 3)(), ctypes.create_unicode_buffer(260)
        psapi.GetModuleInformation(process, module, info, 24)
        psapi.GetModuleBaseNameW(process, module, name, 260)
        found.append((info[0], info[0] + (info[1] & 0xffffffff), name.value))
    k32.CloseHandle(process)
    return found
names = {}
def named(pid, tid):
    if tid in names:
        return names[tid]
    text = '?'
    thread = k32.OpenThread(0x40, 0, tid)
    if thread:
        said, start = ctypes.c_wchar_p(), ctypes.c_uint64()
        k32.GetThreadDescription(thread, ctypes.byref(said))
        ntdll.NtQueryInformationThread(thread, 9, ctypes.byref(start), 8, None)
        home = next((n for low, high, n in modules(pid) if low <= start.value < high), hex(start.value))
        text = f"{said.value or '-'}@{home}".replace(' ', '_')
        k32.CloseHandle(thread)
    names[tid] = text
    return text
def cpu():
    size = 1 << 21
    while True:
        buffer = ctypes.create_string_buffer(size)
        need = ctypes.c_ulong()
        if ntdll.NtQuerySystemInformation(5, buffer, size, ctypes.byref(need)) == 0:
            break
        size = need.value + 65536
    at, seen, threads = 0, {}, {}
    while True:
        step, count = struct.unpack_from('<II', buffer, at)
        user, kernel = struct.unpack_from('<qq', buffer, at + 40)
        length, = struct.unpack_from('<H', buffer, at + 56)
        name, = struct.unpack_from('<Q', buffer, at + 64)
        pid, = struct.unpack_from('<Q', buffer, at + 80)
        text = ctypes.wstring_at(name, length // 2) if name else 'idle'
        seen[pid] = (text, user + kernel)
        if text.lower() in ('myntra concord.exe', 'concord.exe', 'system'):
            for i in range(count):
                k, u = struct.unpack_from('<qq', buffer, at + 256 + 80 * i)
                tid, = struct.unpack_from('<Q', buffer, at + 256 + 80 * i + 48)
                prio, base, switches, state, why = struct.unpack_from('<iiIII', buffer, at + 256 + 80 * i + 56)
                threads[tid] = (text, pid, k, u, prio, state, why, switches)
        if not step:
            return seen, threads
        at += step
cores = os.cpu_count()
(was, before), at = cpu(), now()
while True:
    time.sleep(0.5)
    (seen, threads), to = cpu(), now()
    used = sorted(((took - was.get(pid, (0, 0))[1], name, pid) for pid, (name, took) in seen.items()), reverse=True)
    span = (to - at) * 10000 * cores
    say(f'CPU {to} ' + ' '.join(f'{name}:{100 * took // span}' for took, name, pid in used[:7] if took * 100 >= span * 2))
    for who in ('Myntra Concord.exe', 'concord.exe'):
        busy = []
        for tid, (text, pid, k, u, prio, state, why, switches) in threads.items():
            if text != who:
                continue
            old = before.get(tid, (0, 0, 0, 0, 0, 0, 0, 0))
            busy.append((k - old[2] + u - old[3], k - old[2], prio, state, why, switches - old[7], tid, pid))
        busy.sort(reverse=True)
        one = (to - at) * 10000
        ready = sum(1 for row in busy if row[3] in (1, 7))
        say(f'THREADS {to} {who} n={len(busy)} ready={ready} ' + ' '.join(
            f'{named(pid, tid)}#{tid}:{100 * took // one}%k{100 * k // one}p{prio}s{switches}'
            for took, k, prio, state, why, switches, tid, pid in busy[:7] if took * 100 >= one * 2))
    low = [(tid, prio, state, switches - before.get(tid, (0,) * 8)[7]) for tid, (text, pid, k, u, prio, state, why, switches) in threads.items() if text == 'System' and prio <= 2]
    say(f'THREADS {to} System low ' + ' '.join(f'#{tid}p{prio}{"READY" if state in (1, 7) else ""}s{switches}' for tid, prio, state, switches in low))
    was, before, at = seen, threads, to
''';

/// Another program at work on every processor, at the usual priority.
Future<void> hogProcessors() async {
  if (!Platform.isWindows) return;
  for (var i = 0; i < Platform.numberOfProcessors + 1; i++) {
    final hog = await Process.start(python, [
      '-c',
      "import time\nend = time.time() + 110\nwhile time.time() < end: pass",
    ]);
    unawaited(hog.stdout.drain<void>());
    unawaited(hog.stderr.drain<void>());
  }
  Machine.log('processors taken');
}

Future<void Function()> watchLoad(int port) async {
  if (!Platform.isWindows) return () {};
  final process = await Process.start(python, ['-c', _load, '$port']);
  var started = 0;
  final times = RegExp(r'(CPU|THREADS|sent) (\d+)');
  process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((line) {
        if (line == 'SYNC') {
          started = Clock.now;
          return;
        }
        Machine.log(
          'LOAD ${line.replaceFirstMapped(times, (m) => '${m[1]} ${int.parse(m[2]!) + started}')}',
        );
      });
  process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((line) => Machine.log('LOAD ERR $line'));
  var last = Clock.now;
  final ticks = Timer.periodic(const Duration(milliseconds: 20), (_) {
    final late = Clock.now - last - 20;
    if (late > 150) Machine.log('LOAD LATE $late');
    last = Clock.now;
  });
  return () {
    ticks.cancel();
    process.kill();
  };
}
