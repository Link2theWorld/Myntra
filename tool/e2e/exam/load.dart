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
ntdll = ctypes.windll.ntdll
def cpu():
    size = 1 << 20
    while True:
        buffer = ctypes.create_string_buffer(size)
        need = ctypes.c_ulong()
        if ntdll.NtQuerySystemInformation(5, buffer, size, ctypes.byref(need)) == 0:
            break
        size = need.value + 65536
    raw, at, seen = buffer, 0, {}
    base = ctypes.addressof(buffer)
    while True:
        step, = struct.unpack_from('<I', raw, at)
        user, kernel = struct.unpack_from('<qq', raw, at + 40)
        length, = struct.unpack_from('<H', raw, at + 56)
        name, = struct.unpack_from('<Q', raw, at + 64)
        pid, = struct.unpack_from('<Q', raw, at + 80)
        text = ctypes.wstring_at(name, length // 2) if name else 'idle'
        seen[pid] = (text, user + kernel)
        if not step:
            return seen
        at += step
cores = os.cpu_count()
was, at = cpu(), now()
while True:
    time.sleep(0.5)
    seen, to = cpu(), now()
    used = sorted(((took - was.get(pid, (0, 0))[1], name, pid) for pid, (name, took) in seen.items()), reverse=True)
    span = (to - at) * 10000 * cores
    say(f'CPU {to} ' + ' '.join(f'{name}:{100 * took // span}' for took, name, pid in used[:7] if took * 100 >= span * 2))
    was, at = seen, to
''';

Future<void Function()> watchLoad(int port) async {
  if (!Platform.isWindows) return () {};
  final process = await Process.start(python, ['-c', _load, '$port']);
  var started = 0;
  final times = RegExp(r'(CPU|sent) (\d+)');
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
